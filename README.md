# foxhound-pascal

Port local de [FoxHound](https://github.com/readmet3xt-lab/foxhound), lui-même dérivé de
[VIctory](https://github.com/Marvisak/VIctory), pour faire tourner un titre Xbox Series sur une carte
**NVIDIA Pascal** sous Linux/Proton, sans fenêtre ni injection d'entrées système.

> Ce dépôt ne contient aucun fichier, code ou asset du jeu. Une copie légalement obtenue du titre est
> nécessaire. Ce projet n'est affilié ni au jeu, ni à NVIDIA, ni aux projets amont.

## État actuel

Le port atteint le monde 3D, affiche la plage d'ouverture et laisse le personnage visible, mais **il
n'est pas encore fluide ni validé sur une longue session de jeu**. Les menus tiennent 30 fps ; la
scène de monde mesurée tourne entre **1,3 et 1,6 fps** à 960x540 (4 292 draws, frame 929 ms). Les
runs restent des tests headless automatisés, pas une preuve de gameplay entièrement contrôlable.

> **Ce que la mesure a établi (30/11 - 01/12).** La frame n'est pas un maximum, c'est une **somme** :
> `929,4 ms ≈ GPU 387,0 + CPU 539,3`, avec un résidu de 3,1 ms, soit 0,3 % de recouvrement. L'hôte
> attend la fence après chaque soumission : la carte est inactive pendant toute la préparation, et
> la préparation attend la carte. Conséquence : même avec un GPU infiniment rapide la frame reste à
> 539 ms, et même avec un CPU infiniment rapide elle reste à 387 ms. Le journal complet des mesures
> est dans [`PASCAL-AB.md`](PASCAL-AB.md), le plan qui en découle dans [`PLAN.md`](PLAN.md).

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

### Décomposition de la frame (01/12/2026, 4 292 draws, 929,4 ms)

| Poste | ms | part | Ce que c'est |
|---|---:|---:|---|
| GPU | 387,0 | 41,6 % | travail de la carte, détaillé plus bas |
| copy-back | 208,8 | 22,5 % | recopie vers l'hôte de ce que les shaders écrivent (37,7 Mo/frame) |
| refresh | 184,7 | 19,9 % | refresh des copies hôte de la mémoire du titre avant soumission |
| other | 97,5 | 10,5 % | travail du thread de soumission hors compteurs |
| asset / streaming | 32,4 | 3,5 % | attente de résidence |
| list | 15,9 | 1,7 % | traduction des listes de commandes |

Le GPU ne dépend pas du nombre de draws : 353 ms à 1 331 draws, 365 à 3 669, 358 à 6 891. C'est du
coût fixe de dispatch et d'émulation, pas du raster. Les postes les plus lourds côté carte :

| Programme | ms | commandes | Rôle |
|---|---:|---:|---|
| mesh `f0c7` + pixel `7d85` | 41,80 | 490 | prepass profondeur seul (D16), 85,3 us/draw |
| compute anonyme `90a0692a` | 19,03 | 3 | non identifié |
| compute anonyme `72f552f4` | 13,83 | 1 | non identifié |
| `CS_PedStandardSkinning_5` | 12,52 | 18 | skinning piétons, forme 64 lanes |
| `CS_DepthCopy` | 12,51 | 3 | copie de depth |

### Série du 29/11

GTX 1080 Ti, profil Series S, sortie 1280x720, rendu 853x480, fallback FidelityFX :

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

- **Performance insuffisante** : 1,6 fps au mieux dans le monde ; la frame est la somme du CPU et
  du GPU (929 ms = 387 + 539) parce que l'hôte attend la fence après chaque soumission. 393 ms de
  comptabilité mémoire (copy-back + refresh) ne dépendent pas de la carte.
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

L'ordre vient d'une revue à dix experts (GPU bas niveau, portage console, rétro-ingénierie, Rust,
compilateur de shaders, mémoire virtuelle, profilage, recompilation, assets, sceptique). Le détail
et les portes de décision sont dans [`PLAN.md`](PLAN.md).

1. **Mesurer juste avant de dépenser des mois.** Le 387 ms de GPU est produit par un mode qui soumet
   chaque liste séparément, attend la fence et écrit 4 292 timestamps par frame : la sonde fabrique
   l'absence de recouvrement qu'elle prétend mesurer, et les postes nommés somment à 498 ms pour un
   GPU à 387. Quatre replays (`--pace 0/30/60/120/300`, `--skip-shader`) tranchent en un après-midi.
2. **Rendre au titre son budget mémoire.** `XMemGetWorkingSetStatistics` annonce la bonne limite
   (13,5 Go) mais renvoie le `PagefileUsage` du processus (27 Go) et ne refuse jamais une
   allocation : le titre se croit deux fois au-dessus de son budget et ne s'auto-évince pas. C'est
   l'origine probable des 21 Go de mémoire partagée et des runs qui meurent à 175 s.
3. **Settler à la pièce de 64 Kio** au lieu du span de copie : `stale_under_flights` fusionne toutes
   les plages d'une copie en (min,max), donc un octet à chaque extrémité d'un buffer de plusieurs Mo
   settle la copie entière, et le pipeline de flights dégénère en série. Attendu : 929 -> 430-550 ms.
4. **Mémoire du titre en place** (en réserve) : 1 084 fenêtres refusent l'in-place, dont 369 en pages
   éparpillées ; `OpenExistingHeapFromFileMapping` refuse notre pool en `SEC_RESERVE`. C'est la piste
   qui supprime les 393 ms à la racine, à condition qu'une architecture qui n'a pas de copie du tout
   ne la rende pas inutile — voir [lowtide-vi](https://github.com/tsssgoofy/lowtide-vi).

## Documentation

- [`PASCAL-AB.md`](PASCAL-AB.md) — journal de mesures : chaque tâche, son chiffre, son verdict
  (garder / revertir), y compris les impasses prouvées.
- [`PLAN.md`](PLAN.md) — le plan en phases, avec les portes de décision et les chiffres attendus.

## Crédits et licence

- [FoxHound](https://github.com/readmet3xt-lab/foxhound)
- [VIctory](https://github.com/Marvisak/VIctory)
- [VIctory PR #961](https://github.com/Marvisak/VIctory/pull/961)
- [FF7 Rebirth Mesh-Shaderless patch](https://github.com/JimmyMcThiccus/FF7-Rebirth-Mesh-Shaderless-patch),
  utilisé comme référence pour le schéma meshless.

Licence : `GPL-3.0-or-later`, conformément aux projets amont.
