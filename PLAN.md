# PLAN — 30 fps sur 1080 Ti : ce que dix experts ont conclu

## Le fait qui change tout

La frame est une **somme**, pas un maximum :

    929,4 ms ≈ GPU 387,0 + CPU 539,3   (résidu 3,1 ms = 0,3 % de recouvrement)

copy-back 208,8 + refresh 184,7 + other 97,5 + asset 32,4 + list 15,9 = 539,3.

L'hôte attend la fence après chaque soumission. Personne ne recouvre personne. Corollaire dur : **même avec un GPU infiniment rapide, la frame reste à 539 ms (1,85 fps)** ; même avec un CPU infiniment rapide, elle reste à 387 ms (2,6 fps). Toute la suite du plan découle de ça.

Ce chiffre a été trouvé indépendamment par six agents sur dix, et il est écrit dans le code lui-même (host.rs:3108) : « the card stood idle while we prepared and we stood idle while it ran: in run 86 a frame of 446 ms is 134 ms of preparing, 194 ms of waiting and 78 ms of copying back, one after the other, on the one thread that submits ».

## Phase A — mesurer juste (1-3 jours) — PORTE

Le 387 ms de GPU sort d'un mode qui découpe chaque liste en soumission séparée, attend la fence après chacune, et insère 4 292 timestamps par frame : **la sonde fabrique l'absence de recouvrement qu'elle prétend mesurer**. Et l'attribution ne referme pas (498,3 ms de postes nommés pour un GPU à 387 ms).

Protocole, avec l'outillage déjà présent (`VICTORY_RECORD`, `victory replay`) :
1. `--loops 5 --pace 0` → durée carte réelle de la frame, sans famine CPU.
2. `--pace 0/30/60/120/300` → si le span reste plat, la carte est saturée ; s'il croît 1:1, elle a du mou.
3. `--skip-shader` sur PedStandardSkinning / InverseFFT_Y / InterpolateStrandStyle un par un : chaque poste n'est prouvé que si le span baisse de la valeur prédite (76 / 18 / 33 ms).
4. Comparer `--timing detailed` au défaut : le delta divisé par le nombre de commandes notées est le coût de la sonde elle-même.

PORTE : si le span à pace 0 est ≥ 300 ms, le GPU est vraiment saturé et les phases D s'appliquent. Si le span s'effondre quand on laisse la carte tourner sans l'attendre, alors les 387 ms sont un artefact et le plan se réordonne : B d'abord, D ensuite.

## Phase B — casser la sérialisation (1-2 semaines)

B1. **Settlement à la pièce de 64 Kio, pas au span de copie.** `stale_under_flights` (host.rs:4048) fusionne toutes les plages rafraîchies d'une copie en un seul span (min,max) : un octet touché au début et un à la fin d'une copie de plusieurs Mo forcent le settlement complet. Avec 20 000 refreshes sur 4 500 copies, presque chaque soumission settle tout. Porter les spans à la granularité `shadow.card_piece` / `span.pieces` (déjà utilisés par le relay) et ne settler que les flights ayant déclaré une pièce réellement touchée. Repli `VICTORY_SETTLE_PIECE=0`, garde `VICTORY_REFRESH_CHECK=1` sur 3 frames (doit rester à 0).
Attendu : la frame passe de la somme au max → **929 → 430-550 ms**.

B2. **Vérifier la mesure** : la ligne « the card idle behind us » doit tomber sous ~80 ms et « stood waiting » sous ~40 ms.

PORTE : si la frame reste à 929 avec la carte inactive > 500 ms, les settlements par copie SONT toute l'histoire et B1 n'a pas marché.

## Phase C — supprimer l'ombre : les pages du titre sont la mémoire carte (3-6 semaines)

Les 393 ms n'existent que parce qu'il y a **deux copies**. Or les ombres sont déjà en `D3D12_HEAP_TYPE_CUSTOM / MEMORY_POOL_L0` — le GPU paie déjà le bus pour ces octets. `VICTORY_INPLACE=2` ouvre déjà 324 Mo sans corruption : le chemin zéro-copie existe, il ne couvre que 403 Mo sur ~2 Go, et `Shadow::copy_back_with` retourne déjà 0 quand `place.is_some()`.

Ce qui manque est la **couverture**, et la cause est nommée : `xmem` crée son pool en `SEC_RESERVE`, que `OpenExistingHeapFromFileMapping` refuse.

C1 (1 semaine). Router toutes les fenêtres éligibles sur place ; double-bufferiser les ombres restantes pour que leur copy-back de N s'exécute pendant le GPU de N-1.
C2 (4-6 semaines). `SEC_COMMIT` (ou allocation par fenêtre) pour les pools GPU-visibles ; router `VirtualFree`/`VirtualProtect`/`MEM_DECOMMIT` des plages ouvertes (aujourd'hui erreur 87) ; traduire l'adresse à la soumission : `gpu = section_base + page*64K + offset`.
Garde : `VICTORY_REFRESH_CHECK=1` + diff d'image, pas à l'œil. Jamais de tile mapping sur un heap ouvert.

Attendu : copy-back 208,8 → <20 ms, refresh 184,7 → <20 ms, frame → **~400 ms**, RSS 13,1 → ~5 GiB (fin des morts à 175 s et de la variance).

## Phase D — le GPU (6-10 semaines), dans cet ordre

D1 (**une demi-journée, décide tout**). `exchange_halves` (lower.rs:5003) a déjà des chemins `small`/`local` qui retournent sans LDS ni barrière. Forcer `small=true` pour `CS_PedStandardSkinning_5/_8`, `CS_InterpolateStrands`, `CS_SolvePerVertConstraint`, `CS_WavePerSplineConstraint` et les deux compute anonymes, puis relire les **µs/commande** (jamais le total).
Lecture : ped_5 de 695,6 µs à < 250 µs → l'échange est le coût, D2 est financé. À 600 µs → D2 meurt gratuitement.
Le signal : 695,6 µs/commande pour ped_5 contre 94,6 pour ped_1 et 102,2 pour ped_8, même algorithme — c'est un facteur 7 qui ne peut venir que des points de sérialisation.

D2. Recompiler nativement en 32 lanes les ~10 noyaux chauds nommés (ped 76, cheveux 33, FFT 18, pose 13, compute anonyme 17, prepass 41,8, paire couleur 9,24), avec le traducteur conservé comme **oracle au bit** : capture des entrées/sorties d'un dispatch, exécution des deux, diff, bascule noyau par noyau. C'est ce que T11 ne pouvait pas faire — le skinning a des entrées connues, contrairement aux meshlets.
Attendu : GPU 387 → 200-230 ms.

D3 (option, 1 semaine). Personnages/cheveux à 15 Hz : -55 à -70 ms, visible en plan large.

## Phase E — régime mémoire (3-5 jours)

`XMemGetWorkingSetStatistics` (xmem.rs:2685) annonce le bon plafond (13,5 Go) mais renvoie `PagefileUsage` du process (27 Go) et **ne refuse jamais** : le titre croit être 2× au-dessus de sa limite et ne s'auto-évince pas. Compter la mémoire du titre elle-même, rendre le plafond exécutoire par paliers 13,5 → 11 → 8 Go, en lisant asset/streaming à chaque palier.
Attendu : spill 21,3 → ≤13,5 Go, RSS -3 à -5 GiB, runs de 10 min possibles.

## Ce qui est exclu, et pourquoi

- Culling de petits objets (1,5 fps à 28 % des draws), 39 champs de réglages (aucun gain propre), cache des rings mesh (0 % de hits, dépendant de la vue), miroir BAR (237 vs 208,8), rétrécir le miroir de descripteurs (déjà fait, ~13 ms), intercepter `CreateCommittedResource` (la couche ne possède pas les pages).
- Relinker statiquement le binaire : il n'y a pas de couche d'émulation à sauter, le code est déjà x86-64 natif et les appels GDK sont déjà des `jmp` vers notre HLE ; le bucket « list » fait 15,9 ms.
- Batching des 922 types de commandes : 7-9 ms de plafond.

## Où ça atterrit

    Phase B seule         929 → 430-550 ms   1,8-2,3 fps
    + C                   → ~400 ms          2,5 fps
    + D                   → ~200-250 ms      4-5 fps
    + E et D3             → ~150-180 ms      5,5-6,6 fps
    + FG x2               → 11-13 affichés

**30 fps réels : non.** Le plancher GPU seul est 353 ms (2,8 fps) et il est indépendant du nombre de draws. 33 ms exigerait ~15× sur le GPU et ~20× sur le CPU en même temps.

Le seul levier qui attaque les trois murs à la fois reste la carte : une RDNA3 24 Go supprime l'émulation mesh, l'émulation 64 lanes et le débordement mémoire sans une ligne de code — 6-9 fps réels, 12-18 avec le travail ci-dessus et le FG.

## La première chose à faire, demain matin

Phase A, un après-midi, avec le harnais T22 : quatre replays et un `--skip-shader`. Si le GPU à pace 0 tombe sous 200 ms, tout le plan se réordonne et on économise six semaines de D.
