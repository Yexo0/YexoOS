#!/usr/bin/env bash
# scripts/boot-test.sh — test de démarrage automatique de l'ISO (CI et local).
#
# Démarre l'ISO dans QEMU (UEFI, KVM si disponible), capture le menu GRUB puis
# attend le bureau : il est considéré atteint quand le rouge de l'emblème du fond
# d'écran apparaît au centre de l'écran en 1920x1080. Captures PNG dans le
# dossier de sortie. Code retour 0 si le bureau est atteint dans le délai.
#
# Usage : scripts/boot-test.sh fichier.iso dossier_captures [délai_s]
set -euo pipefail

ISO="${1:?ISO manquante}"
OUT="${2:?dossier de sortie manquant}"
TIMEOUT="${3:-420}"
mkdir -p -- "${OUT}"
OUT="$(cd -- "${OUT}" && pwd)"
TMP="$(mktemp -d)"
trap 'kill "${QEMU_PID:-0}" 2>/dev/null || true; rm -rf -- "${TMP}"' EXIT

# Firmware UEFI (chemins Arch et Debian/Ubuntu)
for code in /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd; do
    [[ -f "${code}" ]] && break
done
vars="${code/CODE/VARS}"
[[ -f "${code}" && -f "${vars}" ]] || { echo "OVMF introuvable" >&2; exit 2; }
cp -- "${vars}" "${TMP}/vars.fd"

accel=(-accel "tcg,thread=multi")
[[ -w /dev/kvm ]] && accel=(-accel kvm -cpu host)
echo "Accélération : ${accel[*]}"

qemu-system-x86_64 "${accel[@]}" -smp 4 -m 4096 -machine q35 \
    -drive "if=pflash,format=raw,readonly=on,file=${code}" -drive "if=pflash,format=raw,file=${TMP}/vars.fd" \
    -cdrom "${ISO}" -device VGA,edid=on,xres=1920,yres=1080 \
    -display none -qmp "unix:${TMP}/qmp.sock,server,nowait" \
    -nic user,model=virtio-net-pci -serial "file:${OUT}/serial.log" &
QEMU_PID=$!

# Pilote QMP minimal (sans dépendance) : capture PPM -> PNG, détection du rouge
python3 - "${TMP}/qmp.sock" "${OUT}" "${TIMEOUT}" <<'PY'
import json, os, socket, struct, sys, time, zlib

sock_path, out, timeout = sys.argv[1], sys.argv[2], int(sys.argv[3])
ACCENT = (255, 70, 85)

def connect():
    for _ in range(100):
        try:
            s = socket.socket(socket.AF_UNIX); s.connect(sock_path); break
        except OSError:
            time.sleep(0.2)
    f = s.makefile("rw"); f.readline()
    cmd(f, {"execute": "qmp_capabilities"})
    return f

def cmd(f, obj):
    f.write(json.dumps(obj) + "\n"); f.flush()
    while True:
        r = json.loads(f.readline())
        if "return" in r or "error" in r:
            return r

def read_ppm(path):
    data = open(path, "rb").read()
    parts, pos = [], 0
    while len(parts) < 4:
        while data[pos:pos + 1].isspace(): pos += 1
        end = pos
        while not data[end:end + 1].isspace(): end += 1
        parts.append(data[pos:end]); pos = end
    w, h = int(parts[1]), int(parts[2])
    return w, h, data[pos + 1:]

def write_png(path, w, h, rgb):
    raw = b"".join(b"\x00" + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
    open(path, "wb").write(png)

def shot(f, name):
    ppm = os.path.join(out, name + ".ppm")
    cmd(f, {"execute": "screendump", "arguments": {"filename": ppm}})
    time.sleep(0.3)
    w, h, rgb = read_ppm(ppm)
    os.remove(ppm)
    return w, h, rgb

def accent_pixels(w, h, rgb, center=True):
    # zone centrale (emblème du fond d'écran) ou tout l'écran, un pixel sur 3
    n = 0
    ys = range(h // 4, h * 3 // 4, 3) if center else range(0, h, 3)
    xs = range(w // 3, w * 2 // 3, 3) if center else range(0, w, 3)
    for y in ys:
        row = y * w * 3
        for x in xs:
            r, g, b = rgb[row + x * 3: row + x * 3 + 3]
            if abs(r - ACCENT[0]) < 30 and abs(g - ACCENT[1]) < 30 and abs(b - ACCENT[2]) < 30:
                n += 1
    return n

f = connect()
start = time.time()
grub_saved = False
while time.time() - start < timeout:
    time.sleep(3)
    w, h, rgb = shot(f, "tmp")
    t = int(time.time() - start)
    if not grub_saved and (w, h) == (1024, 768) and accent_pixels(w, h, rgb, center=False) > 30:
        write_png(os.path.join(out, "1-menu-grub.png"), w, h, rgb)
        grub_saved = True
        print(f"[{t:4d} s] menu GRUB capturé")
    if (w, h) == (1920, 1080) and accent_pixels(w, h, rgb) > 300:
        time.sleep(15)  # laisse le panel et les icônes finir de s'afficher
        w, h, rgb = shot(f, "tmp")
        write_png(os.path.join(out, "2-bureau.png"), w, h, rgb)
        print(f"[{t:4d} s] bureau atteint")
        sys.exit(0)
write_png(os.path.join(out, "echec.png"), w, h, rgb)
print(f"Bureau non atteint en {timeout} s (dernière capture : echec.png)")
sys.exit(1)
PY
