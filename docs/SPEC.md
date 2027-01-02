# Notch Buddy — spécification

Toutes les mesures sont en points macOS. Les valeurs viennent de `reference/notch-buddy.html` (constantes `NW`, `NH`, `EW`, `VIEWS`, `STATES`, `EMOTES`, `PISTES`, `AGENTS`, classe `Bot`). En cas de doute, relire le code du prototype.

---

## 1. Fenêtre et notch

- Une `NSPanel` sans bordure : `styleMask [.borderless, .nonactivatingPanel]`, fond transparent, sans ombre, niveau au-dessus de la barre de menus (`.mainMenu + 3` ou équivalent qui passe au-dessus de la barre et des apps plein écran), `collectionBehavior [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`.
- Taille fixe, posée là où l'island se trouve sur l'écran (§1bis) : par défaut en haut au centre de l'écran qui a un notch, l'island dessinée dedans, collée au bord haut. Seule exception : la vue `web` (§5), pour laquelle la panel grandit le temps de la page.
- **Clics traversants** : la zone transparente ne doit jamais bloquer les clics. Toggle `ignoresMouseEvents` à 60 Hz selon que `NSEvent.mouseLocation` est dans la forme de l'island (plus 6 pt de marge) ou pas.
- La panel peut devenir key uniquement quand un champ texte de l'island a le focus (prompt, mail). Sinon elle ne vole jamais le focus.
- Détection du notch : `NSScreen.safeAreaInsets.top` > 0 et `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`. Largeur du notch `wN` = largeur écran − les deux zones auxiliaires ; hauteur `hN` = `safeAreaInsets.top`. Le prototype utilise `wN = 184`, `hN = 32` : dans l'app, prendre les vraies valeurs.
- Pas d'écran avec notch (Mac de bureau, écran externe ou capot fermé) : afficher sur l'écran principal une barre noire de 80 pt au repos (`hidden`), avec Mochi visible au centre et son animation en pause ; 240 pt en `compact`, en haut au centre. Hauteur plafonnée à 24 pt et à celle de la barre de menus ; personnage et pastilles adaptés à cette hauteur. Le salut se replie vers les dimensions réelles de la barre compacte. La zone de survol au repos ne déborde pas sous la barre. Les vues ouvertes gardent leur largeur de 640 pt.
- Suivi de la souris : polling de `NSEvent.mouseLocation` à chaque frame. Aucune permission nécessaire.

### Forme de l'island
- Rectangle noir `#000`, coins hauts carrés (il se fond dans le bord de l'écran), coins bas arrondis : 14 pt en hidden/peek/compact, 30 pt en expanded.
- Deux « oreilles » concaves de 14 pt aux coins hauts, à l'extérieur, pour que la forme coule dans le bord de l'écran (voir `#island::before/::after` du prototype).

## 1bis. Position, glisser et écrans

L'island n'est plus fixée au notch : on la prend et on la pose où l'on veut, sur n'importe quel écran, et chaque écran garde sa propre place.

### Les places
- **Le notch** (haut centre) : la seule place posée sur la barre de menus, l'island se cache dans l'encoche.
- **Haut gauche, haut droite** : sous la barre de menus (dessus, elle couvrirait le menu  ou les icônes d'état). **Bas gauche, bas centre, bas droite** : sur le Dock, jamais derrière.
- **Un bord gauche ou droit** (`left:<fy>`, `right:<fy>`, le dock d'agents d'OpenBot) : au repos l'island se dresse en **onglet** de 56 pt de large collé au bord (`IslandTabLayout`). Chaque extrémité a une **épaule** : une oreille concave (r 17) qui se fond dans le bord, un court plat, puis un coin convexe (r 20) vers l'arête intérieure — 37 pt par bout, le noir ne touchant le bord qu'aux deux pointes. Dedans, une colonne de pastilles de 34 pt au pas de 54, la première centrée à 47 de la pointe du haut : Mochi (ou le personnage choisi pour l'onglet, `tabCharacter`), le minuteur ou le verre d'eau quand l'un attend, les autres personnages si l'option est cochée (`tabShowsAllCharacters`, quatre au plus), les boutons épinglés (`tabPinned` : les mêmes disques que l'anneau, pastilles et actions — dont **Chat**, qui ouvre la conversation intégrée ou la page de ChatGPT selon le réglage, comme l'onglet Demander de l'en-tête (`AppState.chatTabView`) — ou, bouton par bouton (`tabMascots`, choisi dans Réglages), sa **mascotte** à la place de l'icône : le Mochi de la pastille dans sa couleur, corps de 22 pt rogné au disque, le Mochi du minuteur ou du site dans leur couleur, et pour l'eau le Mochi-verre transparent au niveau du jour ; Réglages, l'Agenda et le Presse-papiers gardent leur symbole. Claude Code et le panneau des agents ne s'épinglent pas à l'onglet), puis un « + » gris de 10 pt sans disque. Les personnages d'une autre pastille y gardent leurs yeux de petit format, ramenés à 78 % (`IslandTabLayout.eyeTrim`) : le grossissement est calculé pour les 12 pt de la barre et, à 34 pt, les yeux mangeaient le visage. **Tout se range sur l'onglet** : n'importe quelle pastille sauf le « + » — Mochi, le repère, un personnage, un bouton épinglé — se presse et se tire vers le haut ou le bas (seuil 4 pt), ce qui la soulève (échelle 1,08, au-dessus des autres) et la fait suivre le pointeur le long de la colonne, à une demi-pas des deux bouts au plus ; les autres s'écartent d'un cran (ressort 0,25 s) ; lâchée, elle prend la place la plus proche et `tabOrder` — la colonne par clé de pastille (`mochi`, `cue`, `character:<id>`, `pinned:<id>`) — suit, `tabPinned` reprenant l'ordre des épinglés. Ce que l'ordre ne nomme pas est arrivé depuis le dernier glissement et passe en fin de colonne, devant le « + », qui est toujours dernier. Une seule pastille n'a nulle part où aller : la presser porte l'onglet, comme l'anse et les épaules — qui restent de toute façon les prises de l'onglet, puisque Mochi se range maintenant au lieu de le porter. **Clic droit (ou Ctrl-clic) sur une pastille : elle quitte l'onglet sur-le-champ**, avec un `pop` — un bouton épinglé se dépingle (`tabPinned`), tout le reste est mis de côté par clé (`tabHidden`) ; le « + » garde ses clics, c'est par lui qu'on les fait revenir, à la place que l'ordre leur gardait. Hauteur 98 + 54 × (pastilles − 1), le « + » compté ; douze pastilles au plus. Le « + » ouvre une petite carte sombre à côté de l'onglet, centrée sur lui (220 de large, lignes de 28, fond `#141518`, bord blanc 3,5 %, rayon 14) : trois groupes séparés d'un filet — ce dont l'onglet est fait (Mochi, le repère « Minuteur et eau », les autres personnages), puis les actions, puis les pastilles — une ligne chacun, cochée si elle est sur l'onglet ; un clic la met ou la retire. Sous la pointe du bas, une **anse** : quart d'arc de rayon 22 centré sur l'axe de l'onglet 17 pt sous la pointe, trait noir de 4 pt à bouts ronds, qui part du haut de son cercle et se courbe vers le bord comme l'épaule au-dessus ; 24 pt sont réservés sous la pointe pour elle, et elle sert à tirer l'onglet. **Survoler l'onglet n'ouvre rien** : un clic sur Mochi ouvre la carte, sur un bouton sa vue, sur le « + » la carte des épingles ; Échap ou un clic ailleurs la ferme. Cachée, l'island devient une bande de 4 pt sur le bord, qui redevient l'onglet au survol et y reste sous le pointeur. Ouverte, la carte sort de ce bord, centrée sur l'onglet, et l'onglet reprend ses épaules en se refermant. **Ouverte d'un clic, la carte attend le pointeur** : centrée sur l'onglet, elle s'ouvre souvent loin d'une pastille du haut ou du bas, et ne se replie que lorsque le pointeur, venu sur elle, la quitte — ou par son X ou Échap (`IslandGrab.HoverGate.afterClickOpen`).
- **Ailleurs** (`free:<fx>,<fy>`, fractions de la zone utile) : la barre compacte posée là, coins tous arrondis. Lâchée à moins de 48 pt du haut ou du bas, elle se colle au bord.
- **Des oreilles contre chaque bord.** Posée contre un bord — le notch, le haut, le bas, un côté — l'island garde son rectangle entier (coins carrés contre le bord, les deux autres arrondis comme avant) et y fond par deux **oreilles** hors du rectangle : un congé concave de 14 pt (`IslandTabLayout.bezelEar`, les `#island::before/::after` du prototype) à chacun de ses deux coins posés sur le bord, dessiné par `IslandShape` dès que `ears` vaut 1 — au repos et ouverte, jamais cachée (la bande de 4 pt n'a pas la place) ni dans la main. Contre le bord du bas, la neige du plancher court sur les oreilles (la couche fait une oreille de plus de chaque côté, découpée à la forme de l'island, oreilles comprises). Seul l'onglet porte à la place les épaules du dock. Un bouton de l'anneau dont le côté fait face à un bord passe dans la rangée du dessous, ou du dessus s'il n'y a pas de place dessous.

### Glisser
- **Prise** : le milieu de l'en-tête d'une carte ouverte (la largeur du notch, que chaque carte laisse vide), l'island au repos tout entière, ou l'anse d'un onglet. Pas sur un écran (`web`, ChatGPT), le salut ou le dépôt de fichier, ni pendant qu'une réponse est en cours d'écriture.
- Appuyer et bouger de **4 pt** : l'island se replie dans sa barre de repos sous la main et la suit, d'un écran à l'autre. `peek` + émote Content. Un clic immobile reste le clic d'avant.
- **Zones** pendant le port, sur l'écran sous le pointeur, à la Wispr Flow : les six places et une bande le long de chaque côté. Rectangles arrondis de 16 pt, fond noir 22 %, trait blanc 55 % de 1,5 pt ; la zone sous le pointeur passe en `#3B9EFF` (fond 22 %, trait 2,5 pt) et montre la silhouette de l'island à l'endroit où elle va se poser. Au-dessus d'une bande latérale, la barre portée se dresse en onglet.
- **Lâcher** sur une zone : l'island s'y pose ; ailleurs : elle reste exactement là. Elle glisse jusqu'à sa place avec le ressort d'ouverture, son `approve`. Elle ne se rouvre pas sous la main qui vient de la poser tant que le pointeur n'est pas sorti une fois.
- Rien ne s'ouvre pendant le port : une notification attend que l'island soit posée.

### Les écrans
- Chaque écran garde sa place (`islandPositions`, par clé d'écran) ; un écran sans place prend celle par défaut. Clé : l'UUID ColorSync, numéroté de gauche à droite quand deux moniteurs identiques partagent le même (`uuid#1`, `uuid#2`).
- Quatre modes : **suivre le pointeur** (une island, sur l'écran du pointeur — par défaut), **tous les écrans** (une island au repos sur chaque écran ; celle de l'écran du pointeur est la vraie, les autres sont des copies au repos — un clic sur une copie y amène la vraie et l'ouvre), **écran principal**, **personnalisé** (les écrans cochés sur la carte, une island sur chacun ; si aucun n'est branché, l'écran principal).
- Lâchée sur un écran hors du mode : écran principal ou un seul écran choisi → ce nouvel écran devient le choix ; plusieurs écrans choisis → l'écran de départ est remplacé par le nouveau ; suivre le pointeur ou tous les écrans → seule la place est retenue.
- Réglages → Island → Comportement : les quatre modes, et une **carte des écrans** tels que macOS les range, avec la petite island de chacun à sa place ; on la fait glisser dans un écran (mêmes zones, à l'échelle) ou vers un autre ; en mode personnalisé, un clic coche un écran ; un menu par écran donne toutes les places par leur nom (clavier, VoiceOver).

### Sur le téléphone
- **iPhone, dans l'app** : deux places, sous les noms du bureau (`phoneIslandPosition` : `top-centre` par défaut, suspendue à la Dynamic Island, ou `bottom-centre`). Ni onglet sur un côté ni place libre. En bas, c'est la même island à l'envers : plate contre le bord bas, coins hauts arrondis (34 pt), elle couvre la barre d'accueil et grandit vers le haut ; l'en-tête reste en haut, comme sur le Mac. Les agents se posent dessus (lus depuis le haut quand ils ne tiennent plus), le toast passe au-dessus, l'onglet Chat grandit vers le haut, et l'island se pose sur le clavier ouvert.
- **Prise** : appui de 0,3 s sur le milieu vide de l'en-tête (entre les onglets et les icônes), sur l'Accueil seulement ; un tap y reste ce qu'il était. L'island lâche son bord (le bandeau de la barre d'état ou de la barre d'accueil se retire, coins tous arrondis, échelle 0,96) et suit le doigt de haut en bas ; `peek`, émote Content, retour haptique léger.
- **Zones** : celles du bureau, une par place, la place plus l'aimant de 48 pt, rognée à l'écran (sur un téléphone, une bande de toute la largeur) ; celle sous le doigt passe en `#3B9EFF` avec la silhouette de l'island. Lâchée sur une zone, l'island s'y pose avec le ressort d'ouverture du Mac, son `approve` et un tic haptique ; lâchée entre les deux, elle revient à sa place.
- Réglages → Where Notchy sits : Haut / Bas (VoiceOver ne peut pas la porter), et Mochi sur l'écran verrouillé.

## 2. Modes de l'island

| Mode | Largeur | Hauteur | Bonhomme | Agents secondaires |
|---|---|---|---|---|
| `hidden` | wN | hN | invisible | invisibles |
| `peek` | wN + 64 | hN | Ø 18, centre x = 19 | invisibles |
| `compact` | wN + 104 | hN | Ø 20, centre x = 27 | grille 2×2 dans l'oreille droite |
| `expanded` | 640 | selon la vue (§5) | selon la vue | selon la vue |

(Ø = diamètre du corps. Le canvas du personnage fait Ø / 0,6 de côté : le corps occupe 60 % du canvas, le reste sert aux particules, mains et badge.)

Grille compact : pastilles Ø 9,5 autour du point (largeur − 27, hN/2), écart ±6. 1 agent : centré. 2 : côte à côte. 3 : deux en haut, un en bas. 4 : carré.

## 3. Règles de comportement (validées par Louis)

1. **Rien ne tourne** → `hidden`. Totalement invisible.
2. **Souris sur le notch** alors que `hidden` → `peek` immédiatement, le bonhomme sort en faisant coucou (mains + son `peek` + son `greet`). Si la souris reste 650 ms → `expanded` (vue `overview`, ou `empty` s'il n'y a aucune tâche). Si elle part pendant le peek → retour `hidden` après 600 ms.
3. **Des tâches tournent et Louis est actif** → `compact` : très fin, le bonhomme visible, il suit la souris des yeux partout sur l'écran.
4. **Survol en compact** → `expanded` après 200 ms. Clic sur le bonhomme en compact → `expanded` tout de suite.
5. **Fermeture auto** : une fois ouverte, l'island se replie après **60 s sans activité** (mouvement de souris sur l'island, clic, frappe). Quitter l'island ne la ferme pas. Pendant les 10 dernières secondes, un trait de 2 pt en bas au centre (160 pt → 0, blanc 35 %) montre le compte à rebours. `Échap` ferme.
6. **Louis absent** (aucun mouvement de souris depuis 3 min, réglable) → `hidden`, même avec des tâches. Au premier mouvement → retour `compact` si des tâches tournent.
7. **Alertes** (permission, question, erreur) : l'island s'ouvre seule sur la vue de l'alerte, **même si Louis est absent**, et reste ouverte (pas de fermeture auto) jusqu'à sa réponse.
8. **Terminé** : l'island s'ouvre sur la vue `finished` pendant 5,2 s, puis retire la tâche et se replie.
9. Plusieurs alertes en même temps : file d'attente, une à la fois, l'ordre d'arrivée.
10. **Focus** : le gros bonhomme représente la tâche en focus (la dernière alerte, sinon la première qui travaille). Les autres tâches sont les mini-bonhommes. Cliquer un mini-bonhomme le met en focus.

## 4. Animations de l'island

- Ouverture / agrandissement : 520 ms, ressort avec léger dépassement, équivalent `cubic-bezier(.32,1.22,.42,1)`. En SwiftUI, partir de `.spring(response: 0.5, dampingFraction: 0.72)` et ajuster à l'œil contre le prototype.
- Fermeture / rétrécissement : 340 ms, `cubic-bezier(.45,0,.2,1)`, sans dépassement.
- Largeur, hauteur, rayon, position et taille du bonhomme, position et taille des mini-bonhommes animent **ensemble** (effet « élément partagé » : les mini-bonhommes passent de la grille aux pastilles puis à la colonne sans disparaître).
- Contenu des vues : sortie 160 ms (opacité 0, flou 8, échelle 0,97) ; entrée 300 ms avec 160 ms de retard (après que le conteneur a commencé à grandir). L'en-tête apparaît avec 300 ms de retard.
- Mini-bonhommes : décalage de 35 ms par index.
- Libellés des pastilles : apparaissent 220 ms après le début du mouvement.
- Au passage en `expanded`, le bonhomme cligne des yeux.
- Sons : `open` à l'ouverture, `close` à la fermeture.

## 5. Vues (mode expanded, largeur 640)

Structure commune : en-tête de 34 pt (onglets à gauche : Vue d'ensemble, Demander, Presse-papiers — la vue `upload` n'a pas d'onglet, elle s'ouvre en faisant glisser un fichier ; à droite : minuteur, réglages, son). Contenu inséré de 36 en haut, 10 à gauche, droite, bas. Cartes : rayon 20, fond `#141518`, bord blanc 3,5 %. Dans les vues autres que `overview`, les mini-bonhommes passent en **colonne** à droite (Ø 16, x = largeur − 31, y = 50 + i × 24) et la carte laisse 42 pt à droite.

Voile de couleur des cartes : dégradé radial depuis le bas (120 % × 90 %, centre 50 % / 130 %), couleur de l'état :
rouge `rgba(244,80,94,.55)`, vert `rgba(52,211,153,.5)`, rose `rgba(244,114,182,.55)`, ambre `rgba(245,165,36,.42)`, cyan `rgba(34,211,238,.38)`, indigo `rgba(99,102,241,.5)`, neutre `rgba(255,255,255,.08)`.

| Vue | Hauteur | Bonhomme (x, Ø) | Contenu | Capture |
|---|---|---|---|---|
| `overview` | 196 | 64, 70 | carte gauche 322 de large : ligne agent + défilé de tâches ; carte droite : pastilles | 03 |
| `empty` | 150 | 70, 62 | « Rien ne tourne pour l'instant. » + bouton « Demander à Claude » | 16 |
| `approval` | 206 | 62, 56 | agent + « Claude Code veut lancer une commande », bloc code, Refuser (N), Toujours autoriser, Autoriser (Y) | 04 |
| `question` | 196 | 62, 56 | agent + question (1/N) + options en boutons (single-select ou multi-select) + « Reply in terminal » ; bouton Send/Next pour multi-select ou multi-questions ; « Other… » → saisie libre | 05 |
| `error` | 190 | 62, 58 | agent + outil, titre, détail en rouge `#FF8D97`, Relancer, Ouvrir dans n8n | 06 |
| `finished` | 170 | 62, 58 | agent + résumé, Voir le terminal, OK | 07 |
| `confused` | 160 | 76, 66 | « Trop de claques d'un coup. » | 08 |
| `upload` | 176 | 140, 62 | zone pointillée, « Dépose tes fichiers ici », étiquettes | 09 |
| `uploading` | 150 | sur la barre, Ø 28 | « Envoi de fichier » + %, barre verte, le bonhomme est le curseur de la barre | 10 |
| `choose` | 170 | 60, 52 | « fichier est prêt. », Poser une question dessus, Envoyer par mail | 11 |
| `mail` | 210 | 56, 46 | champs À, Objet (+ Message optionnel), Envoyer, Annuler | 12 |
| `prompt` | 156 | 52, 44 | pastille de contexte + puce de modèle (clic → sélecteur fournisseur/modèle) + champ + micro + envoyer | 13 |
| `searching` | 156 | 52, 44 | contexte + texte scintillant « Claude lit la page et cherche sur le web… » | 14 |
| `result` | 262 (s'adapte au contenu, max 320) | 52, 44 | titre, 3 lignes de résultat, boutons | 15 |
| `note` | 136 | 60, 50 | message court (mail envoyé, copié, j'ouvre n8n…), se ferme seul après 2 s | — |
| `web` | tout l'écran (§5bis) | absent | le site, en-tête 34 pt : retour, titre de la page, recharger, ouvrir dans le navigateur, fermer | — |

Centre vertical du bonhomme : 36 + (hauteur − 46) / 2, sauf `result` (y = 86).

### Le minuteur (`timer`)

Hauteur 190. Contenu à 108 du bord gauche, 20 du bord droit. Quatre faces dans la même carte, en fondu :

- **Choisir** : trois roues (heures, minutes, secondes) à glisser, lancer, faire défiler ou taper ; à droite Focus 25 min, Pause 5 min, Deep Work 45 min, l'heure à laquelle ça sonnera avec le son choisi, et Démarrer.
- **Les sons** : 11 sons ordinaires et 6 de Noël. Un clic choisit et fait écouter. Son d'origine : Arcade, toute l'année.
- **En cours** : le temps restant en grand, +1 min, pause (entourée d'un anneau), Annuler. Les dix dernières secondes, le chiffre seul.
- **L'alarme** : Répéter, Arrêter. La carte reste une minute, le temps que dure la sonnerie ; la lumière et la cloche restent jusqu'à la réponse. Fermer l'island (✕, Échap) arrête l'alarme. Une autre carte attend derrière elle ; une autorisation passe la première ensuite.

**La lumière.** Autour de l'island, ouverte ou fermée, une ligne de la couleur du minuteur dit ce qu'il reste : toute la longueur au départ, plus rien à la fin. Elle avance sans à-coups, avec le compte à rebours, et chaque changement (départ, pause, +1 min, dernières secondes, alarme) glisse depuis ce qui est à l'écran. En pause elle est grise ; à l'alarme elle suit le son, en couleurs et avec des étincelles pour les sons de Noël ; à la réponse elle devient verte et s'éteint. Sans minuteur il n'y a pas de lumière ; en pause elle reste affichée sans être redessinée. Avec « Réduire les animations », elle change sans bouger.

## 5bis. Le site (vue `web`)

Une intégration qui ne passe pas par une pastille : son icône vit **à côté du notch**, pas dedans.

- **Icône** : tuile arrondie de 22 pt (rayon 0,212 × côté), fond `#15191D`, bord `#303234`, dessinée en code comme le reste — un point central et deux anneaux ouverts vers le haut à gauche, trait `#888FA0`. Rayons relatifs au côté : point 0,059, anneau intérieur 0,126 (ouvert de 106° à 174°), anneau extérieur 0,221 (ouvert de 92° à 227°), angles comptés depuis la droite dans le sens anti-horaire. Au survol : trait et bord éclaircis, échelle 1,09.
- **Place** : centre à (largeur du notch + 160) / 2 + 12 + côté / 2 du centre de l'écran, c'est-à-dire juste à droite de l'island `compact`, qui est son état au repos le plus large — une session qui tourne ne la recouvre donc jamais. Centrée verticalement dans la hauteur du notch. Elle s'efface en `expanded`, là où l'island lui passerait dessus.
- **Clic** : ouvre le site dans l'island, étendue au maximum que l'écran permet (marges de 20 pt sur les côtés, 14 en bas, et la place que le ressort d'ouverture dépasse est gardée en réserve pour que les coins ne soient jamais rognés). La hauteur s'arrête au-dessus du Dock. Mochi sort du cadre, comme pour le salut et le dépôt de fichiers.
- **Fermeture** : le bouton ✕ de l'en-tête, Échap, ou un clic n'importe où ailleurs. Aucune minuterie ne la referme : la page a été ouverte exprès et se lit au rythme du lecteur (`isHeldOpen`). La page est détruite avec l'island — rien ne tourne derrière une island repliée.
- **Navigation** : `WKWebView`, liens web suivis dans l'island ; un lien vers autre chose (mail, schéma d'app) part au système, et seulement si c'est un clic. Les cookies sont persistants, donc une session reste ouverte d'une fois sur l'autre.
- La panel devient key pendant la vue `web`, sans quoi on ne pourrait rien taper dans la page.

### Défilé de tâches (overview)
- Position x = 112 dans la carte, fenêtre de 96 pt avec masque dégradé haut/bas, 4 lignes de 30 pt (précédente, courante, suivante, suivante+1).
- Ligne courante : 14 pt medium, texte scintillant (dégradé gris → blanc → gris qui balaie en 2,2 s). Autres : 13 pt `#5F646D`, icône 14 pt.
- Toutes les 2,8 s, si la tâche en focus travaille : tout monte de 30 pt en 450 ms `cubic-bezier(.3,.9,.3,1)`.
- Dans l'app réelle, les lignes = les dernières actions de la session (outil + cible : « Edit Invoice.swift », « Bash npm test ») ou les nœuds n8n.

### Diff en direct

Quand une étape du fil est une modification de fichier (préfixe interne `\u{E001}`), elle s'affiche avec le nom du fichier et le bilan `+N −M` en couleur. Un clic sur la ligne courante ou la ligne précédente ouvre la carte diff (voir DiffCardView) dans la carte gauche de la vue principale, en remplacement du fil — que la pastille soit intégrée (integration_claude, agent_cursor…) ou non. Échap ou le bouton ← de l'en-tête ferme la carte. La vue Terminé liste les fichiers touchés. En fin de tâche (Stop), la ligne courante du fil passe en texte statique (couleur `#C9CDD4`, sans brillance) tant que la tâche n'est pas relancée ; elle est construite à partir du dernier message de l'assistant (champ `last_assistant_message` de l'événement Stop, nettoyé du Markdown par `DiffEngine.toOneLine`).

### Pastilles (overview)
- 132 × 34, rayon 17, fond couleur de l'agent à 13 %, bord à 32 %, mini-bonhomme Ø 24 centré à 17 pt du bord gauche, libellé 12 pt couleur de l'agent éclaircie de 25 %. Deux colonnes, écart 8, centrées verticalement dans la carte droite (qui commence à x = 342).

### Catalogue de pastilles
Toutes les pastilles déclarées sont définies dans `PillCatalog.all` (source de vérité unique). Quatre catégories :

| Catégorie | Titre | Pastilles | Subtitle (repos) | Subtitle (session) |
|---|---|---|---|---|
| `workspace` | Where you code | VS Code, Cursor, Antigravity *(GitHub only)*, Codex *(GitHub only)* | Integration | Claude Code / Cursor / Codex / Agent |
| `agent` | Agents | Gemini CLI *(GitHub only)* | Agent | Agent |
| `ai` | AI for the chat | Anthropic, Google AI, OpenAI, Ollama, LM Studio | Chat | — |
| `service` | Services | Resend, n8n, Vercel, GitHub, Notion, Cal.com, Stripe, Now Playing *(GitHub only)* | Integration | — |

Couleurs : Cursor `#C0C4CC`, Codex `#2DD4BF`, Gemini CLI `#8AB4F8`, Antigravity `#E879F9`, pastilles IA = `ChatProvider.accentHex` (Ollama `#FACC15`, LM Studio `#A3E635`).

Règles :
- **Claude Code n'est pas une pastille** (décision du propriétaire, 30 novembre 2026), sauf dans le build App Store où c'est la seule (`PillCatalog.alwaysLoadedID`, toujours chargée). Ailleurs, `PillCatalog.available` ne la contient pas : rien ne la charge au repos, les Réglages ne la proposent pas, ni l'onglet ni l'anneau du bord ne peuvent la tenir, et on ne lui choisit pas de personnage. Sa définition reste dans `all` : une session annoncée par les hooks crée sa tâche (`integration_claude`, en tête de liste, nom du projet), comme Cursor et Codex, et `SessionEnd` la retire. Approbations, questions et panneau AI Agents sont inchangés.
- **Focus au repos** (`AppState.restingFocusID`) : la pastille Notifications si elle est active — blanche, celle de l'island, et ce que montre l'Accueil par défaut — sinon la première pastille. C'est elle que porte Mochi tant que rien n'a été demandé.
- De 1 à 4 pastilles actives à la fois (`activeIntegrations`, persisté) : la dernière ne s'éteint pas, une island sans pastille n'a plus de Mochi et se cache. (Build App Store : de 0 à 4, la pastille toujours chargée ne compte pas.)
- Le choix d'Accueil « Pill in focus » (valeur stockée `claudeCode`, d'avant) montre la pastille au focus : sa carte d'intégration, ou le défilé d'une session.
- `removeTask` sur la pastille toujours chargée ou une pastille déclarée + active → reset à `.idle` + `pillBadge = nil` + nom du catalogue (pas de suppression). Sinon → suppression normale.
- `sortTasksByCatalog` : pastilles du catalogue dans l'ordre du catalogue ; pastilles hors catalogue juste après `integration_claude`.
- Pastilles `githubOnly` : exclues des builds App Store (`#if APPSTORE`).
- Hooks (Gemini CLI, Antigravity, Codex) : `isConfigured` = `HookServer.geminiHooksInstalled()` / `agyHooksInstalled()` / `codexHooksInstalled()` sous `#if !APPSTORE`. La section Codex Hooks dans Settings installe les hooks dans `~/.codex/hooks.json` avec le même flux backup + preview que Gemini CLI. Après l'installation, la carte affiche : « run /hooks in Codex or open Hooks in the app's settings to trust them ». Approbations Codex : carte avec Allow et Deny seulement (pas Always) ; updatedPermissions jamais envoyé ; notes « Handled in Codex. » / « Still waiting in Codex. ».
- Pastilles IA (cloud) : `isConfigured` = clé API dans le Keychain. Pastilles IA locales (Ollama, LM Studio) : `isConfigured` = URL serveur non vide (définie via le bouton **Connect** dans Réglages → Chat). Bouton « Chat with… » → change le fournisseur et ouvre la vue `.prompt`.

### Boutons
- Pilule, 12,5 pt medium, fond blanc 9 % (survol 15 %), primaire : fond `#F5F6F8` texte `#0B0C0E`. Appui : échelle 0,94. Raccourcis affichés en petite pastille bordée (Y, N).

## 6. Couleurs des agents (fixes)

| Agent | Couleur |
|---|---|
| Korus | `#FF6B5B` |
| SBE Hub | `#2DD4A7` |
| Morning AI Brief (n8n) | `#F7B32B` |
| Publication IG (n8n) | `#A78BFA` |
| louisraille.fr | `#38BDF8` |
| Autres | prendre dans cet ordre : `#F472B6`, `#34D399`, `#FB923C`, `#60A5FA`, `#E879F9`, puis boucler |

Nom d'une session Claude Code = nom du dossier de travail (`cwd`), avec une table d'alias réglable (ex. `sbe-hub` → « SBE Hub »). Nom d'un workflow n8n = nom du workflow.

## 7. Le personnage : Mochi

Porter la classe `Bot` du prototype **telle quelle** en Swift (`Canvas` dans `TimelineView(.animation(paused:))`). Constantes Mochi (`PISTES.mochi`) :

- R = 0,3 × côté du canvas. Corps : superellipse d'exposant 2,7, rayons rx = 1,14 R, ry = 0,88 R, décalé de +0,06 R vers le bas.
- Dégradé du corps : `#FFFAF5` (haut droite) → `#DDCCBF` (bas gauche). Teinte d'état : dégradé linéaire de bas en haut, couleur d'état à 92 % × tint jusqu'à transparent à −0,25 ry. Ombrage radial (bord 20 % noir) et reflet radial blanc 55 % en haut à droite.
- Joues : deux ellipses rose `rgba(255,120,150,.5 × blush)`, blush minimum 0,35 pour Mochi, suivent le regard.
- Yeux : encre `#1A1412`, largeur 0,25 R, hauteur 0,27 R, écart angulaire ±0,37 rad, inclinaison verticale −0,12 rad. Projection sur une sphère (yaw, pitch, roll) avec raccourci de perspective et découpe par la silhouette : c'est ce qui donne les roulades (les yeux sortent par le haut et reviennent par le bas).
- Regard : suit la souris avec retard (`tanh(dx/260)`, `tanh(dy/200)`, lissage exponentiel). Clignement aléatoire toutes les 2,2 à 5,4 s, double clignement 22 % du temps.
- Mini-bonhommes : même moteur, corps teinté de la couleur de l'agent, badges réduits.
- Canvas du gros bonhomme : 230 pt × 2 (Retina) ; mini : 76 pt × 2.

### Les corps

Mochi classique reste le corps par défaut et se dessine exactement comme avant :
les six autres sont un choix, et une Mochi sans forme choisie ne consulte aucune
de ces tables.

- `round` (Rond), `boxy` (Carré), `fluffy` (Touffu), `pointy` (Pointu),
  `heart` (Cœur), `frog` (Grenouille).
- Les tables sont **générées** par `scripts/generate-mochi-shapes.mjs`, qui écrit
  `NotchBuddy/Sources/App/MochiShape.swift` et `windows/src/mochi/shape.ts` à
  partir d'une seule source : les deux plateformes ne peuvent donc pas diverger.
  Ne jamais modifier ces deux fichiers à la main.
- Chaque corps est un **rayon par direction** (72, 36 et 24 échantillons selon la
  taille), dans les mêmes unités de R que le reste. C'est la même boucle indexée
  par direction que `mochiPath`, donc la morphe en boîte aux lettres fonctionne
  sans changement : l'échantillon *i* du corps et celui du rectangle arrondi sont
  tous deux « la frontière dans la direction θ_i ».
- Tous les corps sont ramenés à **la même aire** que la superellipse classique
  (3,4607 R²), pour qu'aucune forme ne paraisse plus lourde qu'une autre dans la
  même pastille, puis leur rapport largeur/hauteur est rapproché de 45 % de celui
  de Mochi.
- La grenouille porte deux **bulbes** (`sockets`) : des cercles qui font partie de
  la silhouette et dans lesquels la pupille se déplace comme dans un œil, et non
  comme un point sur une sphère. C'est ce qui lui permet de garder une table
  radiale simple alors que sa silhouette complète n'est pas étoilée.
- Ce qui se porte (oreilles, cornes, couronne, béret…) s'accroche au **rayon réel
  de la tête** (`anchor24`), pas à l'ellipsoïde englobant : sans cela une couronne
  flotterait au-dessus de la pointe du Pointu et s'enfoncerait dans les bulbes de
  la Grenouille.
- Fourrure : le bord est bruité radialement (jamais selon la normale, qui
  replierait les creux et fausserait la découpe des yeux) et l'intérieur reçoit
  une tuile de bruit en multiplication. Les deux disparaissent sur les
  mini-bonhommes.
- Vie : chaque corps porte son propre point de compression (`squashAnchorY`), son
  pivot de danse (`pivotY`) et une correction de respiration (`breathScale`) pour
  que toutes les couronnes montent de la même distance que celle de Mochi — les
  durées et les courbes des animations, elles, restent identiques pour tous.

### États (`STATES`)

| Clé | Libellé | Couleur | Teinte | Yeux | Badge | Particularité |
|---|---|---|---|---|---|---|
| `idle` | Au repos | `#E6E9EE` | 0 | pilule | aucun | |
| `working` | Travaille | `#3B9EFF` | 0,72 | pilule | pilule « ••• » animée | |
| `thinking` | Réfléchit | `#8B5CF6` | 0,72 | pilule | « ••• » | regarde en haut à droite |
| `searching` | Cherche | `#6366F1` | 0,72 | pilule | « ••• » | yeux qui balaient de gauche à droite |
| `approval` | Attend ton feu vert | `#F5A524` | 0,78 | grands | « ! » | petits sauts en boucle |
| `question` | Pose une question | `#22D3EE` | 0,75 | pilule | « ? » | tête penchée 0,17 rad |
| `error` | Erreur | `#F4505E` | 0,78 | plats | point rouge | secousse horizontale à l'entrée |
| `finished` | Terminé | `#34D399` | 0,35 | contents (arc) | point vert | roulade complète 950 ms + étincelles |
| `ratelimit` | Limite atteinte | `#FB923C` | 0,72 | fatigués | point orange | gouttes de sueur |
| `sleeping` | Dort | `#94A3B8` | 0,32 | fermés | aucun | respiration, « z » qui montent |
| `dizzy` | Sonné | `#F472B6` | 0,7 | spirales | aucun | double roulade 1,3 s |

Halo derrière le bonhomme : dégradé radial couleur de l'état, opacité 0,2 à 0,6 selon l'état (`glow`, `go`), flou 6.

Correspondance avec les vrais événements : voir `INTEGRATIONS.md`. `ratelimit` = limite d'usage signalée par Claude Code. `sleeping` n'est jamais l'état d'une pastille : c'est ce qu'on dessine quand elle ne sert pas (ci-dessous).

### Qui dort (`PillPresence`)

Un personnage dont personne ne se sert dort : yeux fermés, respiration, « z ». Règle pure, `PillPresence.swift` et son jumeau `windows/src/core/pillPresence.ts`, tenus à la même table (`tests/fixtures/pill-presence.tsv`, `scripts/test-pill-presence.sh`).

- **En cours de lecture** dort quand rien ne joue.
- **Mattermost, Ato, WhatsApp** dorment quand le service est injoignable (déconnecté, en échec, QR à scanner) ; le corps vire alors au gris (55 % vers `#6B7079`), ce qui distingue « déconnecté » de « rien à faire ». Pendant une reconnexion le personnage reste comme il était : les clients alternent « échec » et « connexion » en reculant, et un personnage qui se réveillerait à chaque essai ne dirait rien.
- **Notifications** dort quand aucun service de messages actif n'est connecté.
- Les sessions d'agents et les personnages du minuteur, du site et de l'eau ne dorment jamais par cette règle : leur état dit déjà tout.
- Seule une pastille `idle` dort. Un message en attente ou une erreur se voient, connecté ou non.
- **3 s de grâce** avant de s'endormir (un changement de piste est un instant sans lecture, un socket qui tombe revient souvent en une seconde) ; le réveil est immédiat.
- L'état de la pastille (`task.state`) n'est jamais modifié : les hooks, la boîte de messages, `IslandOwner` et l'Accueil le lisent. `AppState.displayState` et `MiniBotCanvasView` ne changent que le dessin.
- Partout où un personnage est dessiné : onglet latéral, grille de la barre compacte, disques du bord, badge de la carte de lecture, copies sur les autres écrans. Le grand Mochi dort avec la pastille qu'il porte au repos et dans les cartes qui sont les siennes (Accueil, message, liste) ; jamais dans le chat, sur le minuteur, ni devant une approbation ou une question (`IslandOwner.wearsPresence`).
- Ato garde son propre corps : hors ligne (gris, affaissé), paupières closes, avec les « z » du moteur.
- Debug : `NOTCHY_SEED_PRESENCE=integration_music=asleep,integration_mattermost=offline` fige qui dort.

### Émotes (`EMOTES`) et déclencheurs réels

| Émote | Yeux | Extra | Son | Déclencheur |
|---|---|---|---|---|
| Amour | cœurs `#FF4D6D` | joues à fond, cœurs qui montent | `love` | souris immobile 1,9 s sur le bonhomme |
| Surpris | petits points | saut + yeux agrandis | `pop` | quand on l'attrape |
| Fier | étoiles `#F7B32B` | étoiles, tête en arrière | `proud` | résultat de recherche affiché |
| Clin d'œil | un œil fermé | tête penchée | `wink` | mail envoyé, fenêtre attrapée |
| Bâille | fatigués puis fermés | étirement vertical, « z » | `yawn` | juste avant de passer en `sleeping` |
| Content | arcs | joues | — | après une décision, un fichier avalé |
| Agacé | fentes inclinées | halo violet `#A855F7` | `annoyed` | une claque |

### Sans personnage (`hideCharacters`)

Réglage **Characters → Hide the characters**, désactivé par défaut, persisté sous
`hideCharacters` (`hide_characters` côté Rust). Il ne coupe rien d'autre : le
lecteur, Mattermost, Ato, le minuteur, le presse-papiers, les pastilles,
les agents et le dépôt de fichier continuent exactement comme avant. Seuls les
visages disparaissent.

- **Ce qui disparaît** : le Mochi de l'île ouverte (moteur *arrêté*, pas
  seulement masqué), le salut au lancement (la machine passe directement de
  `coucou` à `petit`), la grille 2×2 de mini-bonhommes de la barre compacte, le
  badge sur la pochette du lecteur, le Mochi de l'en-tête ChatGPT, et le
  mini-bonhomme dans chaque pastille (Windows). Claquer, survoler et attraper le
  personnage deviennent inertes : `isBotHit` répond toujours non.
- **Ce qui reste** : le Mochi de la **barre compacte**, et toute la chorégraphie
  du **dépôt de fichier** (`upload`, `uploading`, `choose`) — là, le personnage
  *est* la barre de progression.
- **La gouttière se referme.** Chaque carte réserve à gauche la place du visage
  (98, 108, 116, 118 pt selon la vue) en l'écrivant à la main : `botDiameter: 0`
  arrête le dessin et rien d'autre. Sans personnage, cette marge gauche devient
  la marge droite de la même carte — refermée, et symétrique plutôt que
  simplement plus courte. Mac : `IslandConst.lead(gutter:flush:hidden:)`.
  Windows : `--gutter` / `--flush` posés par `stack()`, et les règles
  `.no-mochi` de `style.css` pour les cartes dont la marge vit dans la feuille.

## 8. Interactions avec le bonhomme

- **Survol** (expanded) : clignement, yeux ×1,08, son `hover`. Immobile 1,9 s → Amour.
- **Clic** en compact/peek → ouvre. **Clic** en expanded → claque : écrasement (70/130/170 ms), Agacé 800 ms, halo violet, sons `slap` + `annoyed`.
- **3 clics en moins de 1,7 s** → état `dizzy` pendant 3,3 s, vue `confused`, son `dizzy`, puis retour à la vue et à l'état d'avant.
- **Glisser** le bonhomme (> 7 pt), sur une carte ouverte : un bonhomme flottant Ø 54 suit le curseur (Surpris + `pop`), celui du notch disparaît. Au repos, appuyer et bouger emporte l'island entière (§1bis). Lâché sur une fenêtre d'une autre app → **attache** (voir INTEGRATIONS §4). Lâché ailleurs → revient dans le notch en 420 ms en rétrécissant.
- **Glisser un fichier** depuis le Finder vers la zone du notch (±220 pt autour du centre, jusqu'à 26 pt sous l'island) → vue `upload`, le bonhomme se transforme en « bac » (morph 380 ms avec rebond) et regarde le fichier. Contour vert et voile vert quand le fichier est au-dessus.
- **Déposer** : le fichier file dans le bonhomme (360 ms), `gulp` à 330 ms, écrasement + Content, retour à la forme ronde à 950 ms, vue `uploading` (1,2 à 2,1 s, `tick` tous les 10 %, correspond à la copie dans le dossier de travail de l'app), son `approve`, puis vue `choose`.
- Plusieurs fichiers : même flux, libellé « 3 fichiers ».

## 9. Sons

Fichiers `assets/sounds/*.wav` (48 kHz stéréo), rendus depuis le moteur du prototype avec un gain ×6. **Volume par défaut du lecteur : 0,12** pour retrouver le niveau du prototype ; le curseur de volume des réglages va de 0 à 0,2. Jouer avec `AVAudioPlayer` préchargés (latence nulle), plusieurs sons peuvent se superposer. Désactivable dans l'en-tête de l'island et dans les réglages (persisté).

| Événement | Son |
|---|---|
| peek / coucou | `peek` + `greet` |
| ouverture / fermeture | `open` / `close` |
| survol du bonhomme / petit clic UI | `hover` / `blip` |
| claque / agacé / sonné | `slap` / `annoyed` / `dizzy` |
| travaille / réfléchit / cherche | `work` / `think` / `search` |
| permission / question / erreur / limite | `approval` / `question` / `error` / `rate` |
| terminé | `finish` |
| décision validée, upload fini | `approve` |
| fichier avalé / progression | `gulp` / `tick` |
| envoi (prompt, mail) / attache fenêtre | `send` / `attach` |
| émotes | `love`, `pop`, `proud`, `wink`, `yawn`, `sleep` |

**Le minuteur** a ses propres sons (`alarm-<id>.wav`) et son propre lecteur : volume à part (0 à 1, défaut 0,6), départ en douceur, boucle sans couture pendant une minute. Sons coupés, l'alarme se voit mais ne s'entend pas.

**Le nouvel an** (`newyear-*.m4a`, `NewYearSoundRules.swift` pour la partition, `NewYearSound.swift` pour le lecteur) : une horloge sur les dix dernières secondes, une cloche au passage, puis les feux. Chaque détonation entendue est celle d'une fusée dessinée : même instant, même côté, d'autant plus forte et plus nette qu'elle éclate près de l'island ; derrière elles, le grondement lointain d'un vrai feu d'artifice. Le tout est mélangé une fois, avant le passage, et suit le volume et la coupure des sons de l'app. Après la visite d'une nouveauté il n'y a pas de compte à rebours, donc pas d'horloge.

Les feux (`boom`, `glitter`, `far`) sont coupés dans un enregistrement du 4 juillet 2010 à Seattle, `20100704-SeattleFireworks.ogg` de Chucktaylor, sur Wikimedia Commons, versé au domaine public par son auteur. L'horloge et la cloche sont synthétisées.

**Le personnage de la carte** (`NewYearMascot.swift`) est celui de la pastille la plus utilisée, compté sur ce Mac (`recapPills` : pastilles ouvertes, réponses parties) et envoyé nulle part. Il porte sa tenue de tous les jours, suit le pointeur des yeux et se penche vers lui, sourit quand il approche et au passage de l'année ; un clic, et ce sont des cœurs. Sur les copies des autres écrans il regarde autour de lui.

Pas de son pour les mises à jour silencieuses (défilé de tâches, mini-bonhommes qui changent d'état sauf alerte).

## 10. Barre de menus et réglages

Petit item dans la barre de menus (icône : silhouette du Mochi, monochrome). Menu : Ouvrir le notch, Lancer la démo (⌃⌥⌘D), Réglages…, Debug ▸ (forcer chaque vue, chaque état, chaque émote, ajouter des tâches factices), Quitter.

Fenêtre Réglages (SwiftUI, simple), sections dans l'ordre d'affichage :
- **Anthropic API** : clé (Trousseau), modèle (défaut `claude-sonnet-4-6` ; liste depuis l'API, voir INTEGRATIONS §5).
- **Chat — other providers** : clé Google AI (Trousseau) ; clé OpenAI (Trousseau). Les modèles se choisissent dans le chat (voir INTEGRATIONS §5bis).
- **Local models** : URL du serveur Ollama (défaut `http://127.0.0.1:11434`) et/ou LM Studio (défaut `http://127.0.0.1:1234`). Bouton **Connect** : vérifie la joignabilité et sauvegarde l'URL. Bouton **Disconnect** : efface l'URL et le cache. Aucune clé requise (voir INTEGRATIONS §5ter).
- **Gemini CLI Hooks** *(build GitHub)* : état des hooks, bouton Installer / Désinstaller.
- **Antigravity Hooks** *(build GitHub)* : état des hooks, bouton Installer / Désinstaller.
- **Integrations** : clé ou token (Trousseau) pour chaque service (n8n, Stripe, GitHub, Vercel, Resend, Notion, Cal.com).
- **Sound** : son on/off, volume ; volume de l'alarme du minuteur, départ en douceur.
- **Behavior** : fermeture après N s d'inactivité ; masquage après N min sans mouvement.
- **Active pills** : pastilles actives (autant que l'on veut, au moins une) ; sélecteur de pastille principale (affiché uniquement si une pastille workspace est active) ; liste par catégorie (voir catalogue §5).
- **Hotkey** : raccourci global pour ouvrir le notch.
- **Startup** : lancer au démarrage (`SMAppService.mainApp`).
- **Characters** : visage par pastille (corps, tête, accessoire, yeux) ; en tête de section, l'interrupteur **Hide the characters** (voir §7). Quand il est activé, le reste du panneau reste affiché mais grisé et inerte.

## 10bis. Menu radial (anneau d'apps)

Le Dock, autour du pointeur. Code : `NotchBuddy/Sources/App/Radial/` (règles pures dans `AppRing*.swift`, testées par `scripts/test-app-ring.sh`). Maquettes : le canvas Claude Design « Notchy — Menu radial ».

- **Ouvrir :** bouton du milieu (avalé, sauf dans les apps de la liste « laisser passer »), ⌥Espace (ou un autre raccourci), bouton latéral au choix, clic ou tap à trois doigts sur le trackpad. L'anneau s'ouvre centré sur le pointeur, sur l'écran du pointeur, décalé juste assez pour rester dans la zone visible.
- **Trois doigts (Mac, hors App Store) :** lus par MultitouchSupport, framework privé chargé à l'exécution (absent = option indisponible), seulement pendant que l'option est active et jamais sur un Magic Mouse. Tap = exactement trois doigts posés à 80 ms près, levés à 100 ms près, en 0,3 s au plus, sans glisser de plus de 3 % de la surface ni appuyer sur un bouton ; il ouvre l'anneau en mode clic. Clic = un clic gauche fait avec exactement trois doigts, compté sur une image de moins de 250 ms ; il ouvre l'anneau tenu, comme le bouton du milieu. Si « Glisser à trois doigts » est actif, le clic reste au système (il presse le bouton dès que trois doigts bougent, comme un clic) et les Réglages le disent ; si « Recherche » est sur le tap à trois doigts, les Réglages préviennent que le tap fera les deux. Retour haptique facultatif quand la cible change. Windows et Linux n'en ont pas besoin : leurs réglages de pavé tactile font déjà d'un tap à trois doigts un clic du milieu.
- **Choisir :** la direction compte, pas la distance, mesurée depuis le point d'appui. Au-delà de 24 pt, la case la plus proche de cette direction est la cible ; elle grossit (×1,35, voisines ×1,15 et ×1,01) et son nom s'affiche au centre. Relâcher = ouvrir. Appui bref (≤ 0,3 s) sans viser = l'anneau reste ouvert pour un clic. Tenu puis relâché sans viser = fermé. Plus de 120 pt au-delà du bord = annulé. Deux appuis rapides au centre = app précédente.
- **Contenu, toujours au même endroit :** Finder à midi, puis les apps du Dock dans l'ordre du Dock (ouvertes ou non) et les apps épinglées, dans le sens horaire ; à gauche de midi, la Corbeille, Notchy, puis les dossiers du Dock ; les apps ouvertes hors Dock remplissent les cases libres entre les deux. Paliers de 8, 12, 16, 20 et 24 cases ; au-delà, la dernière case libre devient « +n ».
- **Notchy :** une case dont les actions (`RadialAction`) s'ouvrent en éventail ; une action indisponible reste grisée à sa place.
- **Personnages :** chaque pastille active a sa case (`AppRingItem.Kind.mascot`, id `mascot:<pillID>`), à gauche de Notchy dans l'ordre de l'onglet latéral, la première contre Notchy ; Corbeille et Notchy ne bougent jamais, et « +n » ne prend que des apps. Le personnage n'a rien derrière lui, ni tuile ni halo de sa couleur (demande de l'utilisateur, 2026-12-22) : 30 pt de corps dans la place de 40 pt d'une icône du Dock, et une ombre en deux couches, une fine qui dessine son contour (un personnage blanc sur un anneau clair n'en a pas d'autre) et celle des icônes sous lui. Seul le Presse-papiers garde sa tuile sombre (40 pt, rayon 9, `#101114`). Il dort et s'estompe par la même règle que partout (`PillPresence`), avec une marque « déconnecté » au coin de son corps. Il n'existe dans l'arbre de vues que pendant que l'anneau est ouvert. Réglages → Menu radial → « Mascots » ; clic droit → Ouvrir, Retirer de l'anneau.
- **Écrire à quelqu'un** : l'éventail de Mattermost (et de WhatsApp) commence par « New message… » puis jusqu'à 5 personnes récentes — leur photo, ou leurs initiales sur la couleur du service. La liste est celle connue à l'ouverture de l'éventail et ne bouge pas tant qu'il est ouvert ; elle est redemandée quand le pointeur arrive sur le personnage, au plus toutes les 5 min. Choisir quelqu'un ferme l'anneau et ouvre la carte directe (Mattermost, Ato) ou la carte `compose` (WhatsApp) de l'island, qui restent ouvertes jusqu'à ce qu'on y écrive (voir « Nouveau message »). Hors ligne, les personnes restent visibles mais grisées.
- **Éventails des personnages** (`AppRingMascots`, table pure, `tests/fixtures/app-ring/mascots.tsv`) : s'ouvrent comme celui de Notchy (250 ms sur la case, ou dès que le pointeur dépasse l'anneau). *En cours de lecture* : volume −, précédent, reculer de N s, lecture/pause, avancer de N s, suivant, volume + — l'ordre de la carte, le volume aux deux bouts ; ces sept boutons **ne ferment pas l'anneau** (on les presse en série), le volume avance par seizièmes comme les touches du Mac, et le centre montre la pochette, « Titre — Artiste » puis le volume qu'on vient de régler. *Mattermost, Ato, WhatsApp* : ouvrir la boîte, reconnecter (grisé tant que c'est connecté ; pour WhatsApp, le QR code quand il en attend un). *Notifications* : ouvrir la file, tout marquer comme lu. Un clic sur le personnage lui-même, éventail ouvert, ouvre sa carte dans l'island.
- **Clavier (mode clic) :** ← → parcourent l'anneau, ↑ ouvre un éventail, ↓ revient, Entrée ouvre, Échap recule d'un niveau, la frappe saute à la première app qui commence par ces lettres.
- **Apparence :** Liquid Glass (macOS 26+), verre dépoli avant, contour sous « Réduire la transparence » ou « Augmenter le contraste ».
- **Accessibilité :** nécessaire pour avaler le clic du milieu et ramener une app au premier plan. Demandée seulement quand on active le menu. Si elle disparaît (mise à jour), une carte dans le notch le dit une fois par version, et l'anneau repart seul quand elle revient.
- **0 % CPU fermé :** pas de tap ni de fil sans déclencheur actif ; le suivi du pointeur n'existe que pendant que l'anneau est ouvert.

## 10ter. Nouveau message (vue `compose`)

La seule carte qui commence une conversation au lieu d'y répondre. On y arrive depuis l'éventail d'un personnage sur l'anneau ; elle prend le clavier en s'ouvrant, parce qu'elle n'apparaît que sur demande. Géométrie de la liste de messages (240 pt, Mochi sur la ligne d'en-tête).

- **Qui** : champ « Search by name… » et, dessous, les personnes récentes ; dès 2 lettres et 250 ms de pause, la recherche du service remplace la liste (ce qui est déjà connu répond tout de suite). Entrée choisit la première. Liste vide : la raison (non connecté, personne de récent, personne trouvé).
- **Quoi** : « To » + photo ou initiales + nom + identifiant ; champ multi-lignes (1 à 5), trombone, flèche d'envoi — les pièces de la boîte de réponse. Un fichier déposé ou collé s'attache comme sur une réponse. L'échec s'affiche au-dessus du champ et le texte reste ; après l'envoi, son « finish » et l'island se replie.
- **Retour** : de l'écriture à la liste si on en venait, sinon à la file du service.
- **Rester ouverte** (cette carte et la carte directe, `IslandView.direct`, où l'on écrit aux gens de Mattermost et d'Ato) : choisir quelqu'un, sur l'anneau ou dans la liste, ouvre la carte et la laisse ouverte, sans délai, où que soit le pointeur. Le pointeur vient dessus puis repart sans que rien ne soit écrit → l'island se replie, comme d'habitude ; si la carte s'est ouverte sous le pointeur, son premier départ ne compte pas (`IslandGrab.HoverGate`, `afterClickOpen(untilVisited:)`). Dès qu'il y a des mots, un fichier ou un enregistrement, elle reste quoi que fasse le pointeur (`ComposeRules.holdsCard`) ; les mots tous effacés, elle attend de nouveau le pointeur. Le curseur ne retient rien : cette carte l'a dès l'ouverture. Le X, Échap et l'envoi la ferment. Un message qui arrive ne prend pas sa place.
- **Mattermost** (`MattermostClient`, API v4) : récents = `GET /users/me/channels`, canaux directs par dernier message (`ComposeRules.mattermostRecents`), puis `POST /users/ids` ; recherche = `POST /users/search` ; le canal direct est créé à l'envoi (`POST /channels/direct`) s'il n'existait pas ; photo = `GET /users/{id}/image`, gardée en mémoire.
- **WhatsApp** : seulement les conversations qui ont écrit pendant cette session (WhatsApp Web ne donne aucune liste), sans recherche côté service.
- **Ato** (`AtoClient`, OData de la console) : récents = « Minha caixa » — tes conversations ouvertes, non mises en veille, par dernier message (`AtoRules.mineQuery`), une par contact ; recherche = `OData/Contacts` dont le nom contient ce qui est tapé, puis les conversations ouvertes de ces contacts en une question (`openConversationsQuery`). On n'écrit que dans une conversation qui est à toi (`AtoRules.reach`) : celle d'un collègue ou sans personne s'ouvre dans la console, et un contact sans conversation ouvre la boîte « nouvelle conversation » de la console avec lui déjà choisi (`AtoEndpoints.newConversationLink`). Notchy ne démarre pas la conversation lui-même : sur WhatsApp le premier message doit être un modèle approuvé de l'entreprise, choisi et rempli (`POST Conversations/outbound` n'accepte du texte libre que pour une destination web chat). Ces lignes portent « Open in Ato ↗ » et Entrée choisit la première personne à qui l'on peut écrire.
- Règles pures dans `MessageCompose.swift` (`scripts/test-message-compose.sh`) ; modèle `MessageComposer`, vue `MessageComposeView`.

## 11. Jalons

Chaque jalon se termine par build + capture + comparaison aux références + commit (voir CLAUDE.md).

- **M0 Base** : vérifier Xcode (`xcodebuild -version`), XcodeGen, `git init`, `project.yml`, app agent qui se lance et affiche le faux contenu. Menu Debug.
- **M1 Island** : panel, détection du notch, 4 modes, règles §3, clics traversants, animations §4, données factices.
- **M2 Personnage** : port de `Bot` (Mochi), tous les états et émotes, mini-bonhommes, halo, badges, particules, mains. Pause quand masqué.
- **M3 Vues** : toutes les vues §5, défilé, pastilles, colonne, élément partagé, voiles. Comparer avec les 16 captures.
- **M4 Sons** : branchement §9, réglages son.
- **M5 Claude Code** : hooks, approbations, questions, saut au terminal (INTEGRATIONS §1).
- **M6 n8n** : polling, erreurs, relance, ouverture (INTEGRATIONS §2).
- **M7 Fichiers** : glisser-déposer, prompt sur fichier, mail via Mail (INTEGRATIONS §3 et §6).
- **M8 Fenêtres + recherche** : attache, capture, URL, API Claude avec recherche web, vue résultat (INTEGRATIONS §4 et §5).
- **M9 Finition** : mode démo (DEMO.md), réglages complets, lancement au démarrage, écran sans notch, mesure CPU/RAM, passe finale de comparaison visuelle.

## 12. Critères d'acceptation

- Côte à côte avec le prototype, Louis ne voit pas de différence sur le personnage, les couleurs, les timings et les sons.
- Aucun clic perdu à cause de la fenêtre transparente.
- Une session Claude Code n'est jamais bloquée par l'app (app fermée, plantée ou lente → le terminal prend le relais).
- Hidden = 0 % CPU ; compact < 3 % ; mémoire < 100 Mo.
- La démo (⌃⌥⌘D) se filme d'une traite sans intervention.

