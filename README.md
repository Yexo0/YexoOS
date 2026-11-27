<p align="center"><img src="branding/out/logo-128.png" width="96" alt="Logo YexoOS"></p>

# YexoOS

**Clé USB live de dépannage basée sur Arch Linux.** Un système qui démarre
sur n'importe quel PC (BIOS ou UEFI) sans rien installer, avec un bureau XFCE
léger, les outils du technicien support et une toolbox maison : la commande
`yexo`.

C'est l'équivalent d'un Hiren's Boot ou d'un SystemRescue, aux couleurs de
[yexofps.org](https://yexofps.org) : fond quasi noir, accents rouges,
JetBrains Mono.

![Bureau YexoOS](docs/captures/bureau.png)

| Menu de démarrage UEFI | Menu de démarrage BIOS |
|---|---|
| ![Menu UEFI](docs/captures/menu-uefi.png) | ![Menu BIOS](docs/captures/menu-bios.png) |
| **Toolbox `yexo`** | **Terminal (fastfetch)** |
| ![Toolbox](docs/captures/toolbox.png) | ![Terminal](docs/captures/terminal.png) |

<details><summary>Rapport « Infos machine » avec le Windows installé (lu dans le registre)</summary>

![Infos Windows](docs/captures/infos-windows.png)

</details>

> Captures prises dans QEMU par le test de démarrage automatique et pendant
> les tests de la toolbox.

---

## Sommaire

- [Ce qu'il y a dedans](#ce-quil-y-a-dedans)
- [Récupérer l'ISO](#récupérer-liso)
- [Flasher la clé](#flasher-la-clé)
- [Démarrer sur la clé](#démarrer-sur-la-clé)
- [Tester dans Hyper-V](#tester-dans-hyper-v)
- [La toolbox `yexo`](#la-toolbox-yexo)
- [Construire l'ISO](#construire-liso)
- [Renommer la distro, changer les couleurs](#renommer-la-distro-changer-les-couleurs)
- [Organisation du dépôt](#organisation-du-dépôt)
- [Performances](#performances)
- [Choix techniques](#choix-techniques)
- [Plus tard](#plus-tard)

---

## Ce qu'il y a dedans

| Domaine | Outils |
|---|---|
| Disques / données | GParted, Disques (gnome-disk-utility), TestDisk / PhotoRec, ddrescue, smartmontools, GSmartControl, nvme-cli, ntfs-3g, exfatprogs, dosfstools, partclone, Clonezilla, fsarchiver, rsync |
| Windows | chntpw (comptes locaux), wimlib (images .wim/.esd), ntfs-3g |
| Réseau | NetworkManager (+ nm-applet, nmtui), nmap, arp-scan, Wireshark, tcpdump, iperf3, mtr, dig (bind), whois, traceroute, ethtool, lldpd (LLDP/CDP), OpenSSH, Remmina + FreeRDP, TigerVNC, OpenVPN, WireGuard, picocom (console série des switchs) |
| Matériel | inxi, lshw, hwinfo, dmidecode, memtester, stress-ng, lm_sensors, usbutils, pciutils, Memtest86+ (BIOS et UEFI) |
| Sécurité | ClamAV |
| Divers | Firefox (en français), Thunar, terminal XFCE, fastfetch, dialog, Papirus, JetBrains Mono, Noto |

Le bureau XFCE démarre automatiquement (utilisateur `yexo`, sudo sans mot de
passe) avec une icône **Toolbox** sur le bureau. Il existe aussi un mode
console sans interface graphique.

## Récupérer l'ISO

- **Version publiée** : onglet *Releases* du dépôt (créée à chaque tag `v*`).
  Le fichier `.sha256` permet de vérifier le téléchargement.
- **Dernier build** : onglet *Actions* → workflow *Build ISO* → dernier run
  vert → artefact `iso` (zip contenant l'ISO et son SHA256, conservé 14 jours).

Vérifier l'empreinte sous Windows (PowerShell) :

```powershell
Get-FileHash .\yexoos-AAAA.MM.JJ-x86_64.iso -Algorithm SHA256
```

Sous Linux :

```bash
sha256sum -c yexoos-AAAA.MM.JJ-x86_64.iso.sha256
```

## Flasher la clé

Clé de 4 Go minimum. **Tout le contenu de la clé est effacé** (sauf avec Ventoy).

- **Rufus** (Windows) : sélectionner la clé puis l'ISO, cliquer sur
  *Démarrer*. Rufus détecte une « image ISOHybride » : choisir
  **« Écrire en mode Image DD »**. Le mode ISO fonctionne souvent, mais le mode
  DD est le seul garanti.
- **Ventoy** : copier simplement le fichier `.iso` sur la clé Ventoy, puis le
  choisir dans le menu Ventoy au démarrage. Pratique pour garder d'autres ISO
  sur la même clé.
- **Linux / macOS** (`dd`) : repérer la clé avec `lsblk` (Linux) ou
  `diskutil list` (macOS), puis :

  ```bash
  sudo dd if=yexoos-AAAA.MM.JJ-x86_64.iso of=/dev/sdX bs=4M conv=fsync oflag=direct status=progress
  ```

  `/dev/sdX` est la clé entière (pas une partition comme `/dev/sdX1`).
  Vérifier deux fois : `dd` écrase sans demander.

## Démarrer sur la clé

1. Brancher la clé et ouvrir le menu de démarrage du PC (selon la marque :
   **F12** Dell/Lenovo, **F9** HP, **F8** Asus, **F11** MSI, **Échap**…).
2. **Secure Boot doit être désactivé** dans le BIOS/UEFI : l'ISO n'est pas
   signée (voir [Plus tard](#plus-tard)). Sur un PC Windows 11, il faudra
   souvent le réactiver après l'intervention.
3. Choisir une entrée dans le menu YexoOS (10 s avant démarrage automatique
   sur le bureau) :

| Entrée | Usage |
|---|---|
| **Bureau graphique** | mode normal |
| **Mode console** | pas d'interface graphique : connexion automatique, fastfetch, commande `yexo` |
| **Bureau, compatibilité vidéo** | écran noir ou image déformée (`nomodeset`) |
| **Bureau, copié en RAM** | tout est chargé en mémoire, la clé peut être retirée (4 Go de RAM conseillés) |
| **Démarrer Windows** (UEFI) | relance le Windows installé sans retirer la clé (entrée affichée seulement si Windows est trouvé) |
| **Test de la mémoire RAM** | Memtest86+, hors système |
| **Paramètres du firmware** (UEFI) | redémarre dans le setup UEFI |

Le clavier est en **AZERTY** et l'interface en français (modifiable dans
`distro.conf`). Sur le bureau, **Alt+Maj** (ou l'indicateur « FR » du panel)
bascule en QWERTY US, pratique sur un portable à clavier anglais.

## Tester dans Hyper-V

1. *Nouvelle machine virtuelle* → **Génération 2**.
2. Mémoire : **4096 Mo minimum**. Décocher *mémoire dynamique* pour tester le
   mode « copié en RAM ».
3. Réseau : *Default Switch* (NAT), ou un commutateur externe pour tester le
   voisin LLDP/CDP sur un vrai switch.
4. Pas de disque dur virtuel nécessaire (ou un petit VHDX pour tester les
   outils disque).
5. Paramètres de la VM → **Sécurité** → **décocher « Activer le démarrage
   sécurisé »**.
6. *Contrôleur SCSI* → *Lecteur de DVD* → fichier image : l'ISO. Dans
   *Microprogramme*, placer le lecteur DVD en premier.

Ou en PowerShell (administrateur) :

```powershell
New-VM -Name YexoOS -Generation 2 -MemoryStartupBytes 4GB -NoVHD -SwitchName "Default Switch"
Set-VMMemory -VMName YexoOS -DynamicMemoryEnabled $false
Set-VMFirmware -VMName YexoOS -EnableSecureBoot Off
Add-VMDvdDrive -VMName YexoOS -Path "C:\ISO\yexoos-AAAA.MM.JJ-x86_64.iso"
Set-VMFirmware -VMName YexoOS -FirstBootDevice (Get-VMDvdDrive -VMName YexoOS)
Start-VM YexoOS; vmconnect localhost YexoOS
```

Hyper-V Gen 2 démarre en UEFI : c'est le menu GRUB thémé qui s'affiche. Les
services d'intégration Hyper-V (`hv_kvp`, `hv_vss`, `hv_fcopy`) sont actifs.

Par défaut, Hyper-V limite l'écran de la VM à 1024x768. Pour un bureau en
1080p (VM éteinte) :

```powershell
Set-VMVideo -VMName YexoOS -HorizontalResolution 1920 -VerticalResolution 1080 -ResolutionType Single
```

La « session améliorée » d'Hyper-V (presse-papiers partagé) n'est pas prise
en charge : utiliser la console de base.

## La toolbox `yexo`

Lancement : icône **Toolbox** sur le bureau, bouton du panel, ou commande
`yexo` dans un terminal ou en mode console. Elle se relance seule en root.

| # | Entrée | Ce que ça fait |
|---|---|---|
| 1 | Infos machine | fabricant, modèle, **n° de série**, carte mère, **version du BIOS**, mode UEFI/Secure Boot, CPU, barrettes de RAM, disques, GPU, cartes réseau, batterie (usure), clé Windows OEM inscrite dans le firmware, et pour chaque **Windows installé** (lu dans le registre) : édition et version (ex. Windows 11 Pro 24H2, build), **nom du PC**, domaine, dernier utilisateur connecté, date d'installation, profils ; export `.txt` |
| 2 | Santé des disques | SMART de tous les disques (SATA, NVMe, et disques en boîtier USB via le pont SAT) avec un verdict **OK / À SURVEILLER / MORT** et la raison (secteurs réalloués, en attente, erreurs CRC = câble, usure NVMe…) ; rapport complet, auto-test court, export |
| 3 | Réseau | IP, passerelle, DNS, test internet pas à pas (passerelle → IP → DNS → HTTPS), **voisin LLDP/CDP** (nom du switch, port, VLAN), scan ARP du sous-réseau puis des ports d'une IP, configuration avec nmtui |
| 4 | Sauvegarde | **profils** : choix de la partition Windows et des profils, copie `rsync` de `Users/` vers une clé, un disque externe ou un **partage réseau** (`\\serveur\partage`, NAS) avec barre de progression, contrôle de l'espace libre, rapport `LISEZMOI-sauvegarde.txt` et liste des fichiers non copiés. **Journaux et BSOD** : minidumps (avec la liste des derniers plantages), journaux d'événements Système / Application / Setup, journaux d'installation (Panther, CBS, setupapi), rapports d'erreurs, et en option `MEMORY.DMP` |
| 5 | Récupération | PhotoRec (fichiers supprimés, enregistrés sur un **autre** disque) et TestDisk (partitions perdues) |
| 6 | Mot de passe Windows | détection de la partition Windows et du fichier SAM, liste des comptes locaux, effacement du mot de passe / déverrouillage / ajout aux administrateurs avec chntpw ; la SAM d'origine est sauvegardée à côté |
| 7 | Clonage | Clonezilla (disque à disque ou image) |
| 8 | Antivirus | scan ClamAV d'une partition montée en lecture seule ; signatures téléchargées si internet, ou chargées depuis une clé |
| 9 | RAM / stress | memtester sur la RAM libre, stress-ng avec températures, explications pour Memtest86+ au démarrage |
| 10 | Bureau à distance | Remmina (RDP, VNC, SSH) |

**Règles de sécurité de la toolbox :**

- tout disque est **monté en lecture seule** par défaut (ext4 sans rejeu du
  journal, XFS sans récupération) ;
- aucune écriture sans **confirmation explicite** : il faut taper `OUI` dans
  une fenêtre qui affiche la partition et le disque concernés (modèle et taille) ;
- **Windows en veille prolongée / Démarrage rapide** (NTFS « hibernated ») ou
  NTFS non démonté proprement : détecté avec `ntfs-3g.probe`, l'écriture est
  refusée avec la marche à suivre (la lecture reste possible) ;
- **BitLocker** : détecté, signalé clairement, jamais touché ;
- chaque action est journalisée dans **`/tmp/yexo-toolbox.log`** (entrée
  *Journal* du menu) ;
- tout ce que la toolbox a monté est démonté en sortie.

Les signatures ClamAV ne sont pas incluses dans l'ISO : environ 400 Mo qui se
compressent mal et qui seraient périmées en quelques jours. Hors ligne,
télécharger `main.cvd`, `daily.cvd` et `bytecode.cvd` depuis
`database.clamav.net` sur un autre PC, les mettre sur une clé et choisir
*Charger les signatures depuis une clé*.

## Construire l'ISO

### Avec GitHub Actions

Le workflow `.github/workflows/build.yml` se déclenche :

- à chaque push sur `main` (et sur les branches `claude/**` de travail) ;
- à la main (*Run workflow*, `workflow_dispatch`) ;
- sur un tag `v*` : création d'une **Release** avec l'ISO et son SHA256.

Il comporte trois jobs :

- **lint** : shellcheck sur tous les scripts, validité des XML et du thème
  dialog, préparation du profil ;
- **build** : place le dossier de travail sur le disque temporaire du runner
  (ou libère de l'espace si besoin), puis
  `docker run --privileged archlinux:latest`, installe `archiso` et `grub`,
  lance `./build.sh`, vérifie la taille de l'ISO (échec au-delà de 2,5 Go,
  avertissement au-delà de 2 Gio, la limite des fichiers de Release) et publie
  l'artefact ;
- **boot-test** : démarre l'ISO dans QEMU en UEFI (`scripts/boot-test.sh`,
  avec KVM quand le runner le permet) et vérifie que le bureau s'affiche
  (détection de l'emblème du fond d'écran). Les captures du menu GRUB et du
  bureau sont publiées en artefact `captures-demarrage`. La Release n'est
  créée que si ce test passe.

Le même test se lance en local : `./scripts/boot-test.sh out/*.iso captures`
(paquets `qemu` et `edk2-ovmf`).

Publier une version :

```bash
git tag v1.0.0
```

```bash
git push origin v1.0.0
```

### En local

Sur Arch Linux :

```bash
sudo pacman -S --needed archiso grub
```

```bash
sudo ./build.sh
```

Sur n'importe quel Linux avec Docker :

```bash
docker run --rm --privileged -v "$PWD:/repo" -w /repo archlinux:latest bash -c 'pacman -Syu --noconfirm archiso grub && ./build.sh'
```

L'ISO arrive dans `out/`. Options de `build.sh` :

- `--fast` : compression zstd au lieu de xz. Build bien plus rapide, ISO
  plus grosse : pour les tests.
- `--prepare-only` : prépare seulement `build/profile` (variables, toolbox,
  visuels) et vérifie les paquets.
- `-w DOSSIER` / `-o DOSSIER` : dossier de travail et de sortie.

`build.sh` copie `profile/` dans `build/profile/`, y ajoute la toolbox et les
visuels, remplace les variables `@NOM@` et vérifie qu'il n'en reste aucune.
Il vérifie aussi avec `pacman -Sp` que tous les paquets existent, puis lance
`mkarchiso -v -w … -o out build/profile`.

## Renommer la distro, changer les couleurs

Tout est centralisé dans deux fichiers :

- **`distro.conf`** : nom affiché (`DISTRO_NAME`), identifiant (`DISTRO_ID`),
  étiquette de l'ISO, sous-titre, texte du logo ASCII (`DISTRO_LOGO_TEXT`),
  utilisateur live, nom de machine, commande de la toolbox, langue, clavier,
  fuseau ;
- **`branding/colors.env`** : toutes les couleurs (fond, texte, accent rouge,
  palette des 16 couleurs du terminal).

Après modification :

```bash
python3 branding/generate.py
```

Le script regénère les fonds d'écran, le splash, le logo, le thème GRUB et
le logo ASCII. Il faut `python-pillow`, et `grub-mkfont` (paquet `grub`) pour
les polices du menu UEFI. Committer les PNG générés, puis builder.

Les fichiers du profil utilisent ces valeurs sous la forme `@DISTRO_NAME@`,
`@COLOR_ACCENT@`, etc. Sur la clé, les scripts lisent `/etc/distro.conf`
(généré au build).

## Organisation du dépôt

```
.
├── distro.conf            # identité de la distro (nom, utilisateur, langue…)
├── build.sh               # prépare le profil et lance mkarchiso
├── profile/               # profil archiso dérivé de releng (v92)
│   ├── profiledef.sh      # nom de l'ISO, modes de boot, permissions des fichiers
│   ├── packages.x86_64    # liste des paquets (core/extra uniquement)
│   ├── grub/              # menu UEFI (le thème vient de branding/out/grub)
│   ├── syslinux/          # menu BIOS
│   └── airootfs/          # fichiers ajoutés au système live
├── branding/
│   ├── colors.env         # toutes les couleurs
│   ├── generate.py        # génère les visuels
│   ├── fonts/             # JetBrains Mono (licence OFL)
│   └── out/               # visuels générés (commités)
├── toolbox/
│   ├── yexo               # menu principal
│   └── lib/               # un module par fonction + fonctions communes
├── scripts/lint.sh        # shellcheck + xmllint + préparation du profil
└── .github/workflows/     # CI
```

## Performances

Une clé live lit tout depuis une image compressée et écrit en RAM : les
réglages visent un démarrage rapide, des applications qui se lancent vite et
une consommation mémoire maîtrisée.

| Réglage | Effet |
|---|---|
| squashfs **zstd niveau 19, blocs de 256 Kio** (au lieu de xz, blocs de 1 Mio) | lecture **4 fois plus rapide** (lancement des applications, démarrage), compression 2 fois plus rapide en CI, pour ~8 % de taille en plus |
| initramfs en **zstd** (au lieu de xz) | décompression plus rapide au démarrage |
| `NoExtract` dans `pacman.conf` : pas de documentation, d'en-têtes C, de traductions hors français/anglais, de thèmes d'icônes inutilisés | ~700 Mio de moins dans le système, image plus petite et plus rapide à lire |
| swap compressé en RAM (**zram**, moitié de la RAM, zstd) + réglages `vm.*` adaptés | pas de blocage quand la mémoire se remplit (Firefox + outils sur une machine à 4 Go) |
| espace d'écriture de la session : 1 Gio (`cow_spacesize`) | évite le « disque plein » de la session live (256 Mio par défaut) |
| démarrage `quiet`, services à la demande (ModemManager, initialisation des clés pacman), minuteries désactivées (man-db, shadow, archlinux-keyring) | moins de travail au démarrage, pas de tâche lourde en arrière-plan |
| bus d'accessibilité et agent polkit non lancés, compositeur désactivé | session plus légère, fenêtres réactives en VM et sans accélération graphique |
| Firefox : cache disque désactivé (cache en mémoire), pas de télémétrie, de Pocket ni de pages d'accueil au premier lancement | démarrage plus rapide, pas d'écriture inutile dans la session |
| toolbox : lecture NTFS avec le pilote noyau `ntfs3` | sauvegardes 2 à 3 fois plus rapides qu'avec ntfs-3g |
| journal système en RAM limité à 48 Mio | mémoire maîtrisée sur les longues sessions |

Mesures sur le même système (lecture de Firefox, Python et des icônes,
cache vidé) :

| Compression | Taille de l'image | Compression | Lecture |
|---|---|---|---|
| xz, blocs 1 Mio (releng) | 1452 Mio | 583 s | 32,4 s |
| zstd 19, blocs 1 Mio | 1517 Mio | 268 s | 15,9 s |
| **zstd 19, blocs 256 Kio** (retenu) | 1573 Mio | 290 s | **8,1 s** |

## Choix techniques

Décisions prises en cours de route, notées ici :

- **Base** : profil `releng` d'archiso v92, la même version que le paquet
  `archiso` des dépôts utilisé par la CI. Paquets des dépôts officiels
  uniquement (core/extra), pas d'AUR. Pas de groupes (`xfce4`,
  `xfce4-goodies`) : les paquets sont listés un par un. Chaque nom a été
  vérifié et `build.sh` revérifie avant chaque build.
- **Retiré de releng** : cloud-init, choose-mirror / reflector, synthèse
  vocale (espeakup, brltty, livecd-talk), archinstall, script d'installation
  automatique.
- **UEFI via GRUB** plutôt que systemd-boot : systemd-boot ne se thème pas.
  Le BIOS reste sur syslinux, dont les menus sont convertis en CP437 au build
  pour afficher les accents.
- **Réseau** : NetworkManager à la place de systemd-networkd + iwd.
  systemd-resolved est conservé et `/etc/resolv.conf` pointe sur son stub,
  que NetworkManager alimente.
- **LLDP** : `lldpd` actif au boot en **écoute seule** (la clé ne s'annonce
  pas sur le réseau), avec CDP, EDP, FDP et SONMP.
- **Heure** : systemd-timesyncd synchronise l'heure dès qu'il y a du
  réseau. L'attente de synchronisation de releng (`systemd-time-wait-sync`)
  est retirée : hors ligne, elle bloquait la fin du démarrage indéfiniment.
- **pacman** : l'initialisation des clés de pacman n'est plus faite au
  démarrage (plusieurs secondes de calcul). Pour installer un paquet sur la
  clé : `sudo systemctl start pacman-init`, puis `sudo pacman -Sy paquet`.
- **SSH** : `sshd` n'est **pas** lancé au boot. Le démarrer à la main si
  besoin, après avoir défini un mot de passe.
- **Utilisateur live** : créé à chaque boot par `live-user.service` (oneshot,
  avant le gestionnaire de connexion et la console). Mot de passe vide pour
  pouvoir se reconnecter après une déconnexion ; SSH refuse les mots de passe
  vides.
- **Branding de `os-release` et `/etc/issue`** : ces fichiers appartiennent au
  paquet `filesystem`. Ils sont réécrits par un hook pacman
  (`distro-branding.hook`) dont le nom le fait passer avant le hook de
  nettoyage `zzzz99-…` de releng, et qui ne porte pas son marqueur.
- **Langue** : français, clavier AZERTY, fuseau Europe/Paris. La palette des
  consoles texte reprend les couleurs de la distro.
- **Couleurs** : neutres repris du CSS de yexofps-site (`#07070a`, `#0d0d12`,
  `#14141b`, `#f3f3f3`) et accent rouge `#ff4655`. Le site n'a pas d'accent
  rouge (ses accents sont violets et bleus) : le rouge vient du cahier des charges.
- **Taille** : objectif sous 2 Gio, la limite des fichiers d'une Release
  GitHub. Pas de polices CJK, pas de signatures ClamAV embarquées.
- **CI** : le build se lance aussi sur les branches `claude/**` pour suivre les
  builds avant la fusion dans `main`.

## Plus tard

- **Secure Boot** : l'ISO n'est pas signée, il faut désactiver Secure Boot
  dans le firmware (et décocher *Démarrage sécurisé* dans Hyper-V Gen 2). Deux
  pistes : signer GRUB et le noyau avec des clés perso et les enrôler (MOK)
  sur chaque machine, ou passer par un `shim` signé Microsoft avec une
  chaîne de signature à maintenir.
- Persistance optionnelle (garder des fichiers entre deux démarrages).

## Licences

Le profil est dérivé d'[archiso](https://github.com/archlinux/archiso)
(GPL-3.0-or-later). JetBrains Mono est sous licence SIL Open Font License 1.1
(`branding/fonts/OFL.txt`).
