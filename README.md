# foxhound-pascal

Port local de [FoxHound](https://github.com/readmet3xt-lab/foxhound), lui-même dérivé de
[VIctory](https://github.com/Marvisak/VIctory), pour faire tourner un titre Xbox Series sur une carte
**NVIDIA Pascal** sous Linux/Proton, sans fenêtre ni injection d'entrées système.

> Ce dépôt ne contient aucun fichier, code ou asset du jeu. Une copie légalement obtenue du titre est
> nécessaire. Ce projet n'est affilié ni au jeu, ni à NVIDIA, ni aux projets amont.

## État actuel

Le port atteint le monde 3D, affiche la plage d'ouverture et laisse le personnage visible, mais **il
n'est pas encore fluide ni validé sur une longue session de jeu**. Les menus tiennent 30 fps ; la
première scène chargée mesurée tient 2 à 3 fps à 720p (4 500 draws, GPU 105-130 ms, préparation
110-150 ms). Les runs restent des tests headless automatisés, pas une preuve de gameplay
entièrement contrôlable.

> **Blocage connu (29/11).** Sept programmes compute du monde font encore déborder la pile des
> workers de pipelines (1 Gio ne suffit pas) dans la compilation vkd3d-proton. L'un d'eux est
> l'upscaler temporel du titre : avec `VICTORY_UPSCALER=6` le monde est noir alors que l'interface
> s'affiche. Le profil utilise donc `VICTORY_UPSCALER=7` (fallback FidelityFX), qui rend l'image.
> Les sept restent dans `VICTORY_LEAVE_OUT` ; les remettre tue les workers et les pipelines du monde
> ne finissent jamais (run own18).

Matériel de référence :

- Linux, Proton Experimental, gamescope headless ;
- Ryzen 7 3700X, 32 Go de RAM ;
- NVIDIA GeForce GTX 1080 Ti, 11 Go de VRAM ;
- profil Series S, build du titre `v1.0.2.1`.

## Apports spécifiques à ce fork

- **Fallback mesh PR #961** : les mesh shaders non pris en charge par Pascal sont traduits en
  compute, puis dessinés par un vertex shader de secours.
- **Émulation des barycentriques** : `SV_Barycentrics` et `attributeAtVertex` sont remplacés par des
  varyings de coins interpolés et une reconstruction des valeurs par sommet.
- **Secours DXC** pour les shaders HLSL internes que le compilateur système sous Proton refuse ou
  dont il retire la root signature.
- **FSR4 de secours** : upscale bilinéaire couleur-only, tone map neutre et composition du second
  plan d'interface. La courbe neutre garde 1.0 comme blanc, compresse les hautes lumières au-dessus
  de 0.8 et encode en sRGB pour une swapchain 8 bits ; `VICTORY_TONEMAP=log|off` permet de revenir à
  l'ancienne courbe ou de la couper. Le FSR4 temporel natif n'est pas reproduit. C'est le chemin
  visible du profil 720p : l'upscaler interne du titre produit un monde noir.
- **`VICTORY_TEXTURE_DROP_MIPS` réellement appliqué** : le switch était documenté mais absent du
  code. Deux mips retirés font passer les textures du monde de 5,7 Go à 1,7 Go et les copies en
  attente de 8,9 Go à 793 Mo (21 134 copies, 424 Mo, run own11). Les textures de moins de
  `VICTORY_TEXTURE_DROP_MIN_KB` Kio (512 par défaut) gardent tous leurs niveaux.
- **Réglages moteur du titre** (PR #3817, sites vérifiés octet par octet) : `VICTORY_LOD_SCALE=0.35`,
  `VICTORY_SMALL_CULL=2.5`, `VICTORY_VEHICLE_LOD_BIAS=0.5`, `VICTORY_LOW_SHADOWS=1024`. Les draws
  du monde passent d'environ 6 000 à 4 500.
- **Port renderer `VICTORY_PORT_VIEWS` + `VICTORY_INPLACE=1`** : les fenêtres de mémoire du titre
  qui sont une région entière commitée (privée ou vue de section) sont utilisées en place au lieu
  d'être copiées. 68 fenêtres (324 Mo) passent en place ; les vues éparpillées gardent leur copie.
- **Mémoire de la carte** : `VICTORY_CARD_BUFFERS=1` et `VICTORY_CARD_WINDOWS_MB=2048` placent les
  buffers et fenêtres du titre sur la carte. Le GPU du monde passe de 258 ms à 105 ms ; sans eux,
  les shaders lisent plusieurs Go par PCIe.
- **Déduplication des pipelines** : plusieurs objets pipeline identiques partagent désormais une
  seule compilation D3D12.
- **Préchauffage des pipelines utilisés** : `VICTORY_PIPELINE_BOOK=1` enregistre les pipelines rencontrés
  et `victory warm --used` les précompile dans le cache du pilote. Utile notamment avec vkd3d-proton,
  qui ne fournit pas `ID3D12PipelineLibrary1`.
- **Garde VRAM headless** : arrêt propre du run avant saturation de la carte.

## Construction

Prérequis : Rust `1.88` ou plus récent. Sous Windows, avec MSVC installé :

```powershell
cargo build --locked --release -p victory
```

Pour les captures, le debug layer D3D12 et les diagnostics :

```powershell
cargo build --locked --release -p victory --features diagnostics
```

Cross-compilation Linux vers Windows avec `cargo-xwin` :

```bash
cargo xwin build --locked --release -p victory --target x86_64-pc-windows-msvc
cargo xwin build --locked --release -p victory --features diagnostics --target x86_64-pc-windows-msvc
```

Les DLL `dxcompiler.dll` et `dxil.dll` doivent être accessibles au runtime. Le script headless les
cherche actuellement dans `/run/media/faster/gta6/victory`.

## Run headless

Le script `scripts/run-headless-perf.sh` est le point d'entrée utilisé pour les mesures :

```bash
scripts/run-headless-perf.sh mon-run
```

Il configure automatiquement :

- `VICTORY_KEYS_FILE` pour les entrées clavier ;
- `VICTORY_CAPTURE` et `VICTORY_CAPTURE_WORLD` pour les images ;
- `VICTORY_BARYCENTRICS=0` et `VICTORY_FSR_FALLBACK=1` ;
- `VICTORY_TEXTURE_DROP_MIPS=2`, `VICTORY_TEXTURE_AWAY_MS=8000` et un budget texture de 512 Mo
  dans le profil 720p (256 Mo hors profil) pour que le monde reste texturé sans saturer la carte ;
- `VICTORY_WIDE_MERGE=1` et `VICTORY_MESH_BYTES_MB=2` ;
- les switches CPU du profil 4 Go (`VICTORY_TEXTURE_NO_WAIT`, `VICTORY_JOIN_COPIES`,
  `VICTORY_CARD_REHASH_RUNS`, `VICTORY_RELAY_COPY`, `VICTORY_INDIRECT_WINDOW`,
  `VICTORY_INDIRECT_BATCH=2`, `VICTORY_CARD_STEPS=2`, `VICTORY_SHOW_AFTER`,
  `VICTORY_UPLOAD_AHEAD`, `VICTORY_MAP_THREADS=1`) ;
- quatre workers de pipelines à 1 Gio de pile (`VICTORY_PIPELINE_STACK_MB`) ;
- un garde VRAM à 9,5 Go.

Le profil `own-upscaler` est le profil 720p utilisé pour les mesures :

```bash
VICTORY_PROFILE=own-upscaler scripts/run-headless-perf.sh mon-run
```

Il règle `VICTORY_OUTPUT=1280x720`, `VICTORY_DISPLAY_MODE=1280x720`,
`VICTORY_RENDER_SCALE=0.75` et `VICTORY_UPSCALER=7` (fallback FidelityFX). Le titre rend à
853x480 et le fallback présente en 1280x720. `VICTORY_UPSCALER=6` (upscaler interne) est noir
tant que ses programmes compute déborderont la pile. Les sites sont comparés octet par octet
avant patch et laissés tels quels si le build du titre diffère.

Le script contient des chemins propres à la machine de développement. Avant de l'utiliser ailleurs,
adapter au minimum :

- `STEAM_COMPAT_MOUNTS` et `STEAM_COMPAT_INSTALL_PATH` ;
- `VICTORY_CONFIG`, `VICTORY_DXC` et `VICTORY_DXIL` ;
- la ligne `cd /d ...` et le chemin de `game_scarlett_master.exe` dans `v-run.cmd` ;
- `PROTONPATH` et `WINEPREFIX`.

### Captures

Avec un binaire `diagnostics`, les images sont écrites dans :

```text
~/.local/share/victory/captures/<nom-du-run>/
```

Pour désactiver les captures régulières du monde :

```bash
VICTORY_CAPTURE_WORLD=0 scripts/run-headless-perf.sh mon-run
```

Pour capturer des frames précises :

```bash
VICTORY_CAPTURE_WORLD=0 VICTORY_CAPTURE_FRAMES=1700,1800 scripts/run-headless-perf.sh mon-run
```

Les logs du runtime Windows sont dans :

```text
~/.local/share/victory/proton/pfx/drive_c/v-run.log
```

### Clavier

Les touches sont lues dans `~/.local/share/victory/keys.txt`, une par ligne, par exemple :

```text
Enter
Down
Enter
Y
Enter
```

Le script vide ce fichier au démarrage ; on peut lui ajouter des lignes pendant le run.

### Garde VRAM

Le seuil par défaut est de **9 500 Mo**, interrogé toutes les 0,5 s. Il peut être modifié :

```bash
VICTORY_VRAM_KILL_MB=8500 scripts/run-headless-perf.sh mon-run
```

La machine de test a déjà subi un blocage système vers 11,1 Go de VRAM. Le seuil de 9 Go laisse une
marge, mais reste plus risqué que l'ancien seuil de 8,5 Go.

## Boucle de développement rapide

Trois outils pour ne plus attendre le garde VRAM après chaque essai :

- **Arrêt après la première frame monde.** `VICTORY_EXIT_AFTER_WORLD_FRAMES=N` (ou
  `VICTORY_EXIT_AFTER_FRAMES`) ferme le run après N frames de 1 000 draws ou plus, à moins de
  800 ms, non noires. Le hook écrit `fps`, `ms` et le nombre de frames dans
  `VICTORY_WORLD_REPORT` puis quitte avec 0. Sans lui, un essai ne s'arrêtait qu'au garde.
- **Mesure automatique.** `scripts/measure.sh <label> [KEY=VALUE ...]` lance le run sans captures,
  attend l'arrêt, extrait fps/GPU/copies/readback/VRAM et ajoute une ligne à
  `~/.local/share/victory/metrics.tsv`. Le log du lanceur (et le garde, s'il a coupé) est dans
  `~/.local/share/victory/measure-launch.log`.
- **Pipelines préchauffés.** `scripts/measure.sh --warm baseline` fait un run d'enregistrement
  (`VICTORY_PIPELINE_BOOK=1`), puis `VICTORY_MODE=warm scripts/run-headless-perf.sh warm`, qui
  lance `victory.exe warm --used --jobs 8` dans le même préfixe. Le cache est dans
  `~/.cache/victory/cache/pipelines` (`warm-done.txt`, `warm-bad.txt` : les sept shaders qui
  débordent y sont notés « hung »). Le chargement mesuré est passé de ~198 s à froid à ~163 s
  avec ce cache.

Le garde reste à 10,4 Go pour ces runs : nvidia-smi compte aussi la mémoire partagée (les copies
de fenêtres du titre, ~4 Go) et le pic du premier chargement atteint 10,4-10,8 Go alors que le
processus n'en tient que 6-6,5 Go. Avec 768 Mo de fenêtres et 256 Mo de buffers sur la carte, le
premier run mesuré est passé : **3 frames monde à 2,82 fps (355 ms/frame) en 171 s**, au lieu de
6-8 min. Si le pic repasse au-dessus du garde avant la frame monde, baisser encore
`VICTORY_CARD_WINDOWS_MB` ou `VICTORY_CARD_BUFFERS_MB` d'un run à l'autre, une variable à la fois.
`victory replay` reste le chemin de quelques secondes pour les changements de couche GPU
(descriptors, textures, tone map), sans boot ni streaming.

## Précharger les pipelines

Après un run ayant enregistré les pipelines avec `VICTORY_PIPELINE_BOOK=1`, lancer dans le même
environnement Proton :

```text
victory.exe warm --used --jobs 8
```

Cela peut prendre plusieurs minutes après une modification du traducteur ou du pilote graphique.
Les fichiers sont conservés dans `~/.cache/victory/cache/pipelines`.

## Dernières mesures

GTX 1080 Ti, profil Series S, sortie 1280x720, rendu 853x480, fallback FidelityFX, 29/11/2026 :

| Scène | Résultat |
|---|---|
| Menus | 30 fps, 10 draws, 0,7-0,9 ms GPU, 1,6-2,1 Go sur la carte |
| Monde, frame stable (own21) | 2,0 fps, 4 533 draws, GPU 258 ms, préparation 106 ms |
| Monde, fenêtres sur la carte 2 Go (own22) | **3,0 fps**, 4 581 draws, GPU 105 ms, préparation 112 ms |
| Monde, + in-place 324 Mo (own23) | 2,5 fps, 4 578 draws, GPU 128 ms, préparation 152 ms |
| Boucle rapide (3 frames, cache chaud, 768 Mo de fenêtres) | **2,82 fps, 355 ms/frame, 171 s par essai** |
| Détail own22 | copies 66 ms (113 Mo), textures 8 ms, readback 49 ms (43 Mo) |
| VRAM own22 | 8,35 Go dans le processus, 9,63 Go au total, arrêt du garde |
| Chargement du monde | pics à 6 000-7 500 draws et 3-6 s/frame |

Le gain GPU de 258 à 105 ms vient de `VICTORY_CARD_WINDOWS_MB=2048` : sans lui, les shaders lisent
plusieurs Go de mémoire du titre par PCIe. Le CPU reste dominé par le miroir (copies et readbacks),
et le garde VRAM arrête encore les runs après quelques frames stables.

## Limites connues

- **Performance insuffisante** : 3 fps au mieux dans le monde ; le thread de préparation reste
  dominé par les copies et readbacks de la mémoire du titre, et 4 500 draws coûtent 105 ms de GPU.
- **Sept compute shaders non compilés** : la pile vkd3d-proton déborde même à 1 Gio. Ils restent
  hors du run ; l'un d'eux est l'upscaler interne du titre, d'où le fallback FidelityFX.
- **Pas de session longue validée** : le garde VRAM arrête les runs vers 9,6-10 Go ; stabilité,
  contrôles et progression complète restent à prouver.
- **Qualité visuelle dégradée** : image très claire (le ciel de coucher de soleil sature), grain de
  l'upscale bilinéaire, rectangle blanc artefactuel près du personnage, effets des compute manquants.
- **FSR4 simplifié** : pas d'historique temporel, de reconstruction de détail ni de motion-vector
  handling complet.
- **Pas de DLSS/Frame Generation sur Pascal** dans ce port.
- **Ray tracing toujours désactivé**.
- **Chemins headless locaux** : le script n'est pas encore portable en l'état.

## Pistes prioritaires

1. **Mémoire du titre en place** : 411 à 476 des fenêtres refusées (run own26) sont une seule
   fenêtre de 4 Mo posée sur des dizaines de régions `MEM_MAPPED` de 64 Kio, chacune commitée et
   accessible en écriture ; 91 à 113 ne sont pas commitées. Un seul buffer D3D12 ne peut pas couvrir
   des pages éparpillées, et les tile mappings dans un heap ouvert sur la mémoire du titre sont
   refusés par le pilote (ils retirent le device). Deux voies : faire allouer par `xmem` les fenêtres
   du page pool de façon contiguë (une section, indices consécutifs), ou garder les copies et les
   accélérer (copies GPU par runs de 64 Kio, sans memcpy CPU ni garde). C'est le levier vers 30 fps.
2. **Déborder la pile vkd3d** : identifier si la récursion est dans `victory-shader` ou dans le
   compilateur DXIL de vkd3d-proton, puis aplatir le DXIL émis ou corriger la récursion. Cela
   restaurerait l'upscaler interne et les effets manquants.
3. **Exposition et tone map** : comparer `VICTORY_TONEMAP=off|log` et l'exposition du titre pour
   éliminer la saturation du ciel et le rectangle blanc.
4. Valider une session de gameplay contrôlable et stable, puis seulement envisager la génération
   d'images.

## Crédits et licence

- [FoxHound](https://github.com/readmet3xt-lab/foxhound)
- [VIctory](https://github.com/Marvisak/VIctory)
- [VIctory PR #961](https://github.com/Marvisak/VIctory/pull/961)
- [FF7 Rebirth Mesh-Shaderless patch](https://github.com/JimmyMcThiccus/FF7-Rebirth-Mesh-Shaderless-patch),
  utilisé comme référence pour le schéma meshless.

Licence : `GPL-3.0-or-later`, conformément aux projets amont.
