# foxhound-pascal

Port local de [FoxHound](https://github.com/readmet3xt-lab/foxhound), lui-même dérivé de
[VIctory](https://github.com/Marvisak/VIctory), pour faire tourner un titre Xbox Series sur une carte
**NVIDIA Pascal** sous Linux/Proton, sans fenêtre ni injection d'entrées système.

> Ce dépôt ne contient aucun fichier, code ou asset du jeu. Une copie légalement obtenue du titre est
> nécessaire. Ce projet n'est affilié ni au jeu, ni à NVIDIA, ni aux projets amont.

## État actuel

Le port atteint désormais le monde 3D et produit une image visible, mais **il n'est pas encore fluide
ni validé sur une longue session de jeu**. Les derniers runs sont des tests headless automatisés,
pas une preuve de gameplay entièrement contrôlable.

> **Blocage connu (29/11).** Le merge de FoxHound v0.8.1 et les correctifs d'image sont sur les
> branches `upstream-v081` et `visual-fix`, mais un shader compute du menu (`32ed072b9f845048`) et
> plusieurs de ses voisins font déborder la pile du traducteur sur un cache froid. Le binaire stable
> précédent reste installé dans le dossier du jeu ; le profil `own-upscaler` et le tone map neutre
> ne pourront être testés qu'après correction de ce débordement (ou préchauffage complet du cache).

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
  l'ancienne courbe ou de la couper. Le FSR4 temporel natif n'est pas reproduit.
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
- `VICTORY_TEXTURE_DROP_MIPS=2`, `VICTORY_TEXTURE_BUDGET_MB=256` et
  `VICTORY_TEXTURE_AWAY_MS=8000` pour que le monde reste texturé sans saturer la carte ;
- `VICTORY_WIDE_MERGE=1` et `VICTORY_MESH_BYTES_MB=8` ;
- un garde VRAM à 9 Go.

Un profil alternatif utilise l'upscaler temporel interne du jeu au lieu du fallback FSR4 :

```bash
VICTORY_PROFILE=own-upscaler scripts/run-headless-perf.sh mon-run
```

Il règle `VICTORY_OUTPUT=1280x720`, `VICTORY_RENDER_SCALE=0.75` et `VICTORY_UPSCALER=6` ; le titre
rend alors 960x540 et présente en 1280x720. Les sites sont comparés octet par octet avant patch et
laissés tels quels si le build du titre diffère.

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

Le seuil par défaut est de **9 000 Mo**, interrogé toutes les 0,5 s. Il peut être modifié :

```bash
VICTORY_VRAM_KILL_MB=8500 scripts/run-headless-perf.sh mon-run
```

La machine de test a déjà subi un blocage système vers 11,1 Go de VRAM. Le seuil de 9 Go laisse une
marge, mais reste plus risqué que l'ancien seuil de 8,5 Go.

## Précharger les pipelines

Après un run ayant enregistré les pipelines avec `VICTORY_PIPELINE_BOOK=1`, lancer dans le même
environnement Proton :

```text
victory.exe warm --used --jobs 8
```

Cela peut prendre plusieurs minutes après une modification du traducteur ou du pilote graphique.
Les fichiers sont conservés dans `~/.cache/victory/cache/pipelines`.

## Dernières mesures

Mesures sans captures, avec pipelines préchauffés et profil mémoire du script :

| Scène | Résultat |
|---|---|
| Menus | environ 30 fps |
| Première frame chargée | 6,8 fps, 375 draws, environ 60 ms de préparation |
| Frame lourde suivante | 1,4 fps, 2 389 draws |
| Frame lourde : détail | copies 123 ms, textures 342 ms, GPU 35 ms, readback 90 ms |
| VRAM | arrêt propre du garde vers 9,0 Go |
| Pipelines mesh refusés | 0 |
| Shaders barycentriques refusés | 0 |

Ces chiffres ne sont pas une moyenne de jeu : ils décrivent les frames disponibles avant l'arrêt du
garde VRAM.

## Limites connues

- **Performance insuffisante** : le thread de préparation reste dominé par les copies et les
  readbacks de la mémoire du titre.
- **Pas de session longue validée** : stabilité, contrôles et progression complète restent à prouver.
- **Qualité visuelle dégradée** : le profil utilise `VICTORY_TEXTURE_DROP_MIPS=4` et un budget texture
  de 32 Mo. Des flous et artefacts sont attendus.
- **FSR4 simplifié** : pas d'historique temporel, de reconstruction de détail ni de motion-vector
  handling complet.
- **Pas de DLSS/Frame Generation sur Pascal** dans ce port.
- **Ray tracing toujours désactivé**.
- **Chemins headless locaux** : le script n'est pas encore portable en l'état.

## Pistes prioritaires

1. Réduire les copies/readbacks mémoire par frame.
2. Étudier le schéma meshless FF7 Rebirth v7 pour remplacer le fallback mesh actuel.
3. Valider une session de gameplay contrôlable et stable.
4. Ajouter FSR 3 Frame Generation seulement après obtention d'un monde stable.

## Crédits et licence

- [FoxHound](https://github.com/readmet3xt-lab/foxhound)
- [VIctory](https://github.com/Marvisak/VIctory)
- [VIctory PR #961](https://github.com/Marvisak/VIctory/pull/961)
- [FF7 Rebirth Mesh-Shaderless patch](https://github.com/JimmyMcThiccus/FF7-Rebirth-Mesh-Shaderless-patch),
  utilisé comme référence pour le schéma meshless.

Licence : `GPL-3.0-or-later`, conformément aux projets amont.
