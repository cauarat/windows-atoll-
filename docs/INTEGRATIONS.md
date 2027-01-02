# Notch Buddy — intégrations

Règle d'or : **vérifier la doc officielle au moment d'implémenter**. Les formats ci-dessous sont le plan, pas une garantie. Sources à relire :
- Hooks Claude Code : https://code.claude.com/docs/en/hooks
- API Claude (Messages, outil de recherche web, modèles) : https://docs.claude.com/en/api/overview
- API publique n8n : `{URL de l'instance}/api/v1/docs` (playground de l'instance de Louis)

---

## 1. Claude Code (sessions de Louis)

### Architecture
```
claude (terminal, VS Code, app Claude)
  └─ hook "command" ─► nb-hook (petit exécutable Swift, livré avec l'app)
                         └─ socket Unix ─► Notch Buddy.app
                         ◄─ décision (pour PermissionRequest)
```
- `nb-hook` (script shell) et `nb-hook.py` (relais Python) : écrits par l'app (`HookServer.swift`). Version GitHub : au lancement, dans `~/Library/Application Support/NotchBuddy/`. Version App Store : à l'installation des hooks, dans `~/.claude/coucou/`. Voir `docs/AGENTS.md` pour les autres agents qui utilisent ces scripts.
- Socket : `~/Library/Application Support/NotchBuddy/nb.sock` (version GitHub) ou `~/Library/Containers/fr.louisraille.Coucou/Data/nb.sock` (version App Store). Dossier en 0700, socket en 0600. Connexions du même utilisateur seulement (vérification `getpeereid`). 1 Mio et 5 s maximum par message, 32 connexions simultanées.
- `nb-hook [--agent <nom>] <Event>` lit le JSON du hook sur stdin, ajoute le contexte du terminal (`TERM_PROGRAM`, `ITERM_SESSION_ID`, `TERM_SESSION_ID`, `__CFBundleIdentifier`, le tty trouvé en remontant les processus parents, `cwd`) et, si `--agent` est fourni, le champ `coucou_agent`, puis l'envoie à l'app.
- **Si l'app ne répond pas en 300 ms, `nb-hook` sort en code 0 sans rien écrire** : Claude Code continue normalement. Jamais de blocage.
- Champ optionnel `coucou_agent` : nom en minuscules, chiffres et tirets, 24 caractères au plus. Si absent ou invalide, l'événement va dans la pastille Claude. Voir `docs/AGENTS.md` pour les autres agents.

### Événements à brancher et état du bonhomme
| Hook | Effet dans l'app |
|---|---|
| `SessionStart` | crée la tâche (nom = dossier), état `idle` |
| `UserPromptSubmit` | état `thinking`, ligne du défilé = début du prompt |
| `PreToolUse` | état `working`, ligne = outil + cible (« Edit Invoice.swift », « Bash npm test ») |
| `PostToolUse` / `PostToolUseFailure` | met à jour la ligne ; un échec reste `working` |
| `PermissionRequest` | alerte `approval` (voir plus bas) |
| `Notification` | selon le type : attente d'entrée → `question` si une question est posée, sinon rien ; limite d'usage → `ratelimit` |
| `Stop` | état `finished` → vue `finished` 5,2 s, résumé = dernière phrase utile de la réponse si disponible |
| `StopFailure` (si présent dans la doc) | alerte `error` |
| `SubagentStart` / `SubagentStop` | afficher « + sous-agent » dans le défilé |
| `SessionEnd` | retire la tâche |

Vérifier dans la doc la liste exacte des événements et leurs champs.

### Approuver depuis le notch
- Sur `PermissionRequest`, `nb-hook` **attend** la décision de l'app (défaut 110 s, réglable) puis écrit sur stdout le JSON de décision du hook (d'après la doc actuelle : `hookSpecificOutput` avec `decision.behavior` = `allow` ou `deny`). Timeout du hook dans settings.json : décision + 10 s.
- Pas de réponse avant le délai, ou app fermée → aucune sortie, le terminal affiche sa demande habituelle. Si Louis répond dans le terminal, l'app retire l'alerte au prochain événement de la session.
- Un bug a été signalé où `deny` était ignoré sur `PermissionRequest` (issue GitHub anthropics/claude-code #19298). **Tester allow et deny** ; si deny ne marche pas, basculer la décision sur `PreToolUse` (`permissionDecision`) pour les outils concernés.
- « Toujours autoriser » : si la doc permet de renvoyer une règle de permission persistante, l'utiliser. Sinon l'app garde sa propre liste (projet + outil + motif de commande) et répond `allow` automatiquement ensuite. Liste visible et supprimable dans les réglages.
- Raccourcis Y / N quand la vue `approval` est ouverte.

### Répondre aux questions (`AskUserQuestion`)
- **Claude Code 2.1.85+** : `AskUserQuestion` arrive en `PreToolUse` (avec `matcher: "AskUserQuestion"`), non plus en `PermissionRequest`. Un hook dédié avec `--ask` et un timeout de 130 s est requis dans `settings.json`. Si ce hook manque, l'app affiche la bannière « Hooks outdated — update them to answer Claude's questions from the notch » dans les réglages et propose la mise à jour.
- `PermissionRequest` pour `AskUserQuestion` : l'app répond `{"permissionDecision":"ask"}` immédiatement (no-op) et n'affiche pas de carte.
- `PreToolUse` général pour `AskUserQuestion` : l'app ignore l'événement (pas de mise à jour de l'état `.working`).
- `tool_input.questions` : tableau de 1 à 4 questions, chacune avec `question` (texte), `header` (≤ 12 car.), `options` (2 à 4, chacune `label` + `description`), `multiSelect`.
- L'app parse en un modèle Foundation (`AskQuestion`) ; si le parse échoue, nb-hook.py n'émet rien → Claude Code re-pose la question dans le terminal.
- La vue `question` affiche une question à la fois (compteur 1/N), les options en grille fluide (`ChipFlowLayout`), un champ libre « Other… », et un lien « Reply in terminal » dans l'en-tête (envoie `ask`, aucune sortie).
- Single-select : clic = réponse immédiate (pas de bouton Send). Multi-select : toggles + bouton Send/Next, désactivé tant qu'aucun choix.
- Réponse via socket : `{"decision":"answer","answers":{"<question>":"<label>"}}`. Multi-select : valeur `[String]` (tableau, Claude Code 2.1.136+). Single-select et « Other… » : valeur `String`.
- nb-hook.py `--ask` : si `decision == 'answer'` → émet `hookSpecificOutput` avec `hookEventName: "PreToolUse"`, `permissionDecision: "allow"` et `updatedInput: {questions, answers}` — Claude Code reçoit les réponses et continue.
- Fallback : si l'app ne répond pas (absente, timeout 125 s) ou renvoie `ask`, nb-hook n'émet rien → Claude Code re-pose la question dans le terminal.

### Sauter au terminal
| Contexte capté | Action |
|---|---|
| `TERM_PROGRAM=Apple_Terminal` + tty | AppleScript Terminal : sélectionner l'onglet dont le `tty` correspond, activer |
| `TERM_PROGRAM=iTerm.app` + `ITERM_SESSION_ID` | AppleScript iTerm : sélectionner la session, activer |
| `TERM_PROGRAM=vscode` | ouvrir le dossier `cwd` dans VS Code ou Cursor (selon `__CFBundleIdentifier`) |
| Ghostty, Warp, autre | activer l'app |
| rien (app Claude) | activer l'app Claude |
Demande l'autorisation Automatisation la première fois (normal).

### Installation des hooks

**Aucune des deux plateformes n'a plus d'interface pour cela.** Sur macOS, la page de réglages « Agents » portait les boutons Installer / Désinstaller, le relais `statusLine` et le tableau de bord AI Agents : tout est parti. Sur Windows, la section « Claude Code » de la page de réglages portait les mêmes boutons, avec son diff et sa sauvegarde ; elle est partie aussi, avec les commandes `hooks_preview` / `hooks_apply` et le code Rust qui écrivait `settings.json`.

Ce qui reste, des deux côtés : le relais est toujours posé sur le disque à chaque lancement (`HookServer.installHookScript()` écrit `nb-hook` et `nb-hook.py` ; `hooks::ensure_hook_exe()` pose `coucou-hook`), le serveur de socket répond toujours, et `hooks::status()` lit toujours `settings.json` pour savoir si la pastille Claude Code doit s'allumer. Les installations existantes continuent de fonctionner sans rien faire.

L'enregistrement dans `~/.claude/settings.json` est donc à faire à la main. Procédure :
1. Lire `~/.claude/settings.json` (le créer s'il n'existe pas).
2. Copier en `~/.claude/settings.json.bak-AAAAMMJJ-HHMM`.
3. **Fusionner** : ajouter les entrées sans toucher aux hooks existants. Sur Windows la commande est le chemin de l'exe en slashes avant, entre guillemets, suivi du nom de l'événement — Claude Code passe par Git Bash, et tout ce qui ressemble à PowerShell ou cmd casse. Sur macOS, chemin de `nb-hook` entre guillemets (il contient un espace).
4. Relire le fichier et vérifier avant d'écrire.

Un hook par événement, avec son `timeout` en secondes. `PermissionRequest` attend un humain, d'où le délai de décision + 10 s :

| Événement | Timeout | Événement | Timeout |
|---|---|---|---|
| `SessionStart` | 10 | `Stop` | 10 |
| `SessionEnd` | 10 | `StopFailure` | 10 |
| `UserPromptSubmit` | 10 | `SubagentStart` | 10 |
| `PreToolUse` | 10 | `SubagentStop` | 10 |
| `PostToolUse` | 10 | `Notification` | 10 |
| `PostToolUseFailure` | 10 | **`PermissionRequest`** | **120** |

Sur macOS s'ajoute un `PreToolUse` dédié à `AskUserQuestion` (`nb-hook --ask`, timeout 130 s, Claude Code 2.1.85+). Cette table était la constante `HOOK_EVENTS` de `windows/src-tauri/src/hooks.rs`, retirée avec le reste : elle vit ici maintenant.

---

## 1ter. Diff en direct (live diff)

Sur `PostToolUse` pour `Edit`, `MultiEdit` et `Write` (Claude Code, Cursor), l'app calcule un diff ligne à ligne et l'affiche dans le fil de l'île.

**Données**
- `Edit` : `old_string → new_string`
- `MultiEdit` : liste `edits`, chaque entrée `old_string → new_string`
- `Write` : `content` — tout le contenu est compté en ajout (on ne lit jamais le fichier sur le disque)
- Le diff est calculé localement (Foundation, jamais de lecture sur le disque).
- Limite : 200 Ko de texte combiné ou 4 000 lignes combinées → bilan seul, "Diff too large".
- Mémoire : 50 diffs max par session, les plus anciens sont oubliés ; tout effacé à la fin de la session (`SessionEnd`) ou après une heure sans activité.

**Fil (TickerView)** — les étapes de modification affichent le nom du fichier, `+N` en vert `#22C55E` et `−M` en rouge `#F4505E`, petits et monospacés.

**Carte diff** — un clic sur une étape de modification ouvre la carte diff dans la vue principale :
- En-tête : nom du fichier + bilan + bouton ↗ (ouvre dans VS Code via `code -g fichier:ligne`, sinon `NSWorkspace`)
- Lignes en monospace 10,5 pt, fond vert ou rouge à 12 %, symbole +/− en marge, 3 lignes de contexte
- Défilement vertical ; Échap ou clic sur l'en-tête pour revenir au fil

**Vue Terminé (FinishedView)** — liste les fichiers touchés (nom + bilan, 4 au plus, puis "+ N more"). Un clic affiche la carte diff du dernier diff connu pour ce fichier.

---

## 2. n8n (workflows de Louis)

- Réglages : URL de l'instance (probablement `https://n8nlouis.dcsys.tech`, **à confirmer avec Louis**) et clé API n8n (Trousseau). La clé se crée dans n8n : Settings → n8n API.
- Le Mac joint n8n, pas l'inverse : **polling** toutes les 5 s de l'API publique :
  - noms des workflows : `GET /api/v1/workflows` (cache 10 min) ;
  - exécutions récentes : `GET /api/v1/executions` avec filtres de statut et `limit`.
- Mapping :
  - exécution en cours → tâche `working` (si l'API expose les exécutions en cours ; sinon n8n n'apparaît qu'aux erreurs et aux succès, c'est acceptable) ;
  - nouvelle exécution en erreur → alerte `error`, détail = nœud en échec + message (`GET /api/v1/executions/{id}?includeData=true`) ;
  - succès → mini-bonhomme `finished` 3 s en compact, **sans** ouvrir l'island (sinon trop de bruit), sauf réglage contraire.
- Boutons :
  - « Relancer » → endpoint de retry de l'API publique (vérifier sa présence et son chemin dans le playground de l'instance). S'il n'existe pas : ouvrir l'exécution dans n8n.
  - « Ouvrir dans n8n » → ouvrir `{URL}/workflow/{workflowId}/executions/{executionId}` dans le navigateur par défaut.
- Réglage « workflows suivis » : tous par défaut, liste à cocher.

---

## 3. Fichiers déposés

- Glisser-déposer natif sur la panel (types `fileURL`). Copier les fichiers dans `~/Library/Application Support/NotchBuddy/inbox/` (c'est la phase `uploading`).
- Vue `choose` :
  - **Poser une question dessus** → vue `prompt` avec une pastille du fichier. Envoi à l'API Claude (§5) : PDF en bloc `document`, images en bloc `image`, texte et code (≤ 200 Ko) en texte. Autres types : message « Je ne sais pas lire ce format, mais je peux l'envoyer par mail. »
  - **Envoyer par mail** → vue `mail` (§6).
- Nettoyer l'inbox après 7 jours.

---

## 4. Attacher le bonhomme à une fenêtre

1. Au lâcher, trouver la fenêtre sous le point : `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`, première fenêtre de couche 0 qui n'est pas la nôtre et contient le point. Récupérer app, titre, cadre.
2. Afficher le **halo** : une panel transparente, non cliquable, posée sur le cadre de la fenêtre. Bordure conique arc-en-ciel de 3 pt qui tourne en 3 s (`#FF6B5B → #F7B32B → #2DD4A7 → #38BDF8 → #A78BFA → #F472B6`), voile multicolore en mode multiply qui respire (voir `.attach` du prototype), fondu d'entrée 600 ms. Son `attach`, émote Clin d'œil.
3. Contexte envoyé à Claude :
   - capture de la fenêtre avec ScreenCaptureKit (`SCScreenshotManager`), redimensionnée à 1568 px de large max ;
   - si c'est Safari, Chrome, Arc ou Brave : URL et titre de l'onglet actif via AppleScript.
4. Vue `prompt` avec la pastille « Safari, escale.fr » (app + domaine), focus sur le champ.
5. Le halo reste pendant `searching`, disparaît quand le résultat s'affiche ou quand l'island se ferme.

Permissions : Enregistrement de l'écran (capture) et Automatisation (navigateur). Si refusées : on continue sans capture ou sans URL, et on le dit en une ligne dans la vue.

---

## 5. API Claude (recherche)

- `POST https://api.anthropic.com/v1/messages`, en-têtes `x-api-key`, `anthropic-version`, `content-type: application/json` (versions à vérifier dans la doc).
- Modèle par défaut : `claude-sonnet-4-6`, choisi dans Settings → Anthropic API **ou depuis la puce de modèle dans la vue `.prompt`**. La liste est récupérée à l'ouverture des réglages via `GET /v1/models?limit=100` (en-têtes `x-api-key` et `anthropic-version: 2023-06-01`) ; si l'appel échoue ou qu'il n'y a pas de clé, une liste de secours est utilisée (`claude-sonnet-4-6`, `claude-sonnet-5-5`, `claude-opus-5-5`, `claude-haiku-4-5-20251001`). Un champ libre permet d'entrer n'importe quel identifiant. Si le modèle sauvegardé n'est pas dans la liste, le sélecteur reste sur « Custom… ». Dans le chat, si le modèle enregistré n'est pas dans la liste reçue, le premier dont l'identifiant contient « sonnet », sinon le premier de la liste.
- Erreurs de l'API : affiche `error.message` au lieu du JSON brut. Pour un `not_found_error`, affiche « Model not found: \<id\>. Pick another one in Settings. »
- Outil de recherche web côté serveur de l'API : l'identifiant de type à jour est dans la doc (au moment d'écrire, `web_search_20250305`) ; `max_uses` 5.
- Prompt système (français) : répondre court, pour un affichage dans le notch, au format JSON strict :
  ```json
  { "title": "…", "items": [ { "label": "…", "detail": "…", "url": "…" } ], "note": "…" }
  ```
  3 items maximum. Si le JSON est invalide : afficher le texte brut (3 lignes max) dans la vue `result`.
- Contenu du message utilisateur : capture (bloc image) + « URL : … / Titre : … / Demande : … », ou fichier (§3) + demande, ou demande seule (onglet Demander).
- Pendant l'appel : état `searching`, vue `searching`, texte scintillant. Réponse : état `finished`, vue `result`, émote Fier, son `finish`.
- Boutons du résultat : « Ouvrir » (premier lien, seulement s'il est en http ou https ; sinon le bouton est grisé), « Copier » (texte), « Fermer ».
- Erreur réseau ou clé invalide : état `error`, vue `note` avec la raison en une phrase et « Ouvre les réglages pour vérifier la clé ».
- Micro (bouton du champ) : dictée `SFSpeechRecognizer` en `fr-FR`, sur l'appareil si possible. Optionnel (M9). Si la permission est refusée, masquer le bouton.

---

## 5bis. Autres fournisseurs du chat (Google AI, OpenAI)

Clés dans Settings → Chat — other providers (Trousseau : `google-api-key`, `openai-api-key`). La liste des modèles est récupérée à l'ouverture du chat selon le fournisseur :

- **Google AI (Gemini)** : `GET https://generativelanguage.googleapis.com/v1beta/openai/models` (en-tête `Authorization: Bearer <clé>`) — on retire le préfixe `models/`, on filtre les modèles dont l'identifiant contient `embed`, `imagen`, `veo`, `aqa`, `tts`, `audio` ou `live`. Dans le chat, si le modèle enregistré n'est pas dans la liste reçue, le premier dont l'identifiant contient « flash », sinon le premier de la liste. Endpoint du chat : `POST https://generativelanguage.googleapis.com/v1beta/openai/chat/completions`.
- **OpenAI** : `GET https://api.openai.com/v1/models` (en-tête `Authorization: Bearer <clé>`) — triés par champ `created` décroissant, on filtre les modèles dont l'identifiant contient `embed`, `tts`, `whisper`, `dall-e`, `audio`, `realtime`, `moderat`, `codex`, `computer-use`, `transcribe`, `image`, `sora`, `babbage`, `davinci` ou `instruct`. Dans le chat, si le modèle enregistré n'est pas dans la liste reçue, le premier dont l'identifiant contient « mini », sinon le premier de la liste. Endpoint du chat : `POST https://api.openai.com/v1/chat/completions`.

Ce qui est envoyé au fournisseur lors d'un échange : le texte saisi et la conversation en cours. Si une fenêtre est attachée : nom de l'app, titre et URL. Si un fichier est attaché : son nom seulement (le contenu d'un fichier ne part que chez Anthropic).

Voir le catalogue de pastilles dans `docs/SPEC.md` (section « Catalogue de pastilles ») pour les pastilles `ai_google` et `ai_openai`.

---

## 5ter. Modèles locaux (Ollama / LM Studio)

**IDs de pastilles** : `ai_ollama` (jaune `#FACC15`), `ai_lmstudio` (vert citron `#A3E635`)  
**Catégorie** : AI for the chat  
**Plateforme** : macOS uniquement

Connexion à un serveur local compatible OpenAI. Aucune clé d'API requise.

### Connexion

Réglages → Chat → Local models → **Connect**. Coucou envoie une requête `GET /v1/models` au serveur. Si le serveur répond avec des modèles, l'URL est sauvegardée et le fournisseur apparaît dans le sélecteur de modèle. Les modèles d'embedding (`nomic-embed-text`, `bge-*`, etc.) sont filtrés automatiquement.

### Streaming

Les messages sont diffusés token par token via `POST /v1/chat/completions` avec `"stream": true`. Les blocs de raisonnement (`<think>…</think>`, utilisés par des modèles comme DeepSeek-R1) sont masqués dans la bulle de chat tant que le bloc est ouvert, puis retirés de la réponse finale.

### Pièces jointes

Les fichiers texte sont envoyés en ligne, tronqués à 24 000 caractères. Images et PDF : seul le nom du fichier est envoyé.

### Déconnexion

Réglages → Chat → Local models → **Disconnect**. Efface l'URL sauvegardée et le cache des modèles. Si un fournisseur local était actif dans le chat, le chat revient sur Anthropic.

---

## 6. Mail (app Mail du Mac)

- Vue `mail` : À (obligatoire, validation d'adresse), Objet (prérempli : nom du fichier), Message (optionnel, une ligne).
- Envoi uniquement au clic sur « Envoyer », via AppleScript (`NSAppleScript`) sur Mail :
  ```applescript
  tell application "Mail"
    set m to make new outgoing message with properties {subject:"…", content:"…", visible:false}
    tell m
      make new to recipient at end of to recipients with properties {address:"…"}
      make new attachment with properties {file name:(POSIX file "…")} at after the last paragraph of content
    end tell
    delay 1
    send m
  end tell
  ```
  Le `delay` laisse le temps à la pièce jointe d'être prise en compte (comportement connu de Mail). `Info.plist` : `NSAppleEventsUsageDescription`.
- Succès : vue `note` « Mail envoyé à … », émote Clin d'œil, son `send`. Échec : état `error` avec la raison.

---

## 6bis. Le site dans le notch

Une intégration sans pastille : une icône posée à côté du notch ouvre un site dans l'island.

- URL : `https://caus-macbook-pro.tail8e18f9.ts.net/` — une machine du tailnet, donc rien ne sort vers un service tiers. Elle est écrite une seule fois, dans `NotchSite.url` (`NotchBuddy/Sources/App/NotchSite.swift`).
- Pas d'entrée dans `PillCatalog` : la vue ne s'ouvre pas depuis l'island mais depuis l'icône, et aucune vue existante ne change.
- Rendu par `WKWebView`, API publique uniquement (`underPageBackgroundColor` pour le fond autour de la page, jamais `drawsBackground` en KVC). Magasin de données par défaut : une connexion survit à la fermeture de la page.
- Schémas suivis dans l'island : `http`, `https`, `about`, `blob`. Tout le reste est annulé et remis au système — et seulement si la navigation vient d'un clic, pour qu'une page ne puisse pas lancer une app toute seule.
- Aucune permission macOS supplémentaire. Pas de réseau vers autre chose que le site.
- Forme, place et fermeture : §5bis de `SPEC.md`.

---

## 6ter. WhatsApp (le compte de l'utilisateur)

WhatsApp n'a pas d'API pour un compte personnel. L'intégration est donc WhatsApp Web lui-même, gardé ouvert hors de la vue, et un script injecté qui en fait une source de messages comme Mattermost et Ato : carte dans le notch, liste, Home, bannière, réponse.

- **Lien.** Réglages → WhatsApp → « Connect WhatsApp » ouvre la page dans une fenêtre pour scanner le QR code avec le téléphone (Réglages → Appareils connectés → Connecter un appareil). La fenêtre se ferme toute seule une fois l'appareil lié. Pas de mot de passe : la session est celle de WhatsApp Web, dans un magasin de données à elle (`WKWebsiteDataStore(forIdentifier:)` sur le Mac, un profil WebView2 à part sous Windows). « Unlink » efface ce magasin.
- **Lien depuis l'accueil.** L'écran « Let's connect your messages » de la bienvenue montre le même QR code sans ouvrir de fenêtre : la page se charge hors de la vue, le pont en envoie l'image (`showCode`, puis un événement `code` à chaque renouvellement, soit toutes les 20 s environ) et l'écran la dessine. Le code n'est ni écrit sur le disque ni journalisé. Sans code au bout de 60 s, la ligne le dit et propose « Try again ». Fermer la ligne ou quitter l'écran arrête la page ; si le code venait de disparaître (téléphone qui scanne), elle garde 180 s pour montrer les conversations.
- **Quand ça tourne.** Uniquement quand la pastille `integration_whatsapp` est allumée et que la machine a déjà été liée. Sinon rien n'est chargé (`about:blank` sous Windows). Coût assumé : un processus WebKit/WebView2 (~300 Mo) tant que la pastille est allumée, et donc pas 0 % CPU dans ce cas-là. Sur le Mac la page n'est dans aucune fenêtre ; `inactiveSchedulingPolicy = .none` empêche WebKit de la suspendre.
- **Le pont.** `shared/whatsapp-bridge.js`, un seul fichier pour les deux plateformes, injecté au début du document :
  - remplace `Notification` par une version toujours « granted » qui transmet chaque notification au lieu de l'afficher ;
  - dit à la page qu'elle est dans un onglet en arrière-plan (`visibilityState`, `hasFocus`) : c'est ce qui la fait notifier, et ce qui évite de marquer les messages comme lus avant la réponse ;
  - signale `qr` / `connected` / `loading` par un `MutationObserver`, sans polling ;
  - répond : ouvre la conversation (via le `onclick` de la notification, sinon par la recherche), tape le texte et l'envoie, puis colle une image ou dépose tout autre fichier sur la conversation et l'envoie. Un message vocal part comme fichier audio (`.m4a` sur le Mac, `.wav` sous Windows), pas comme note vocale enregistrée dans WhatsApp, qui demanderait de l'Ogg/Opus et l'API interne.
  - remarque qu'une conversation a été lue ou répondue ailleurs — sur le téléphone, dans l'app WhatsApp — en regardant sa ligne dans la liste des conversations, et envoie `settled` avec le nom de la conversation tel que la notification l'avait donné (voir « Une notification se range d'elle-même »). Il regarde seulement : aucune ligne n'est cliquée, rien n'est focalisé, et ce que WhatsApp croit lu ne change pas.
  - donne le son d'un message vocal (`media`) et retrouve les messages arrivés pendant que la page n'était pas là (`catchUp`). Les deux passent par les modules de la page elle-même (`window.require`), en lecture seule : aucune notification ne porte ces choses. Chaque module est demandé au moment de s'en servir ; s'il a changé, le vocal redevient une ligne de texte et le reste continue.
  - Tous les sélecteurs sont dans la table `SELECTORS` en tête du fichier : WhatsApp change son HTML sans prévenir, c'est là qu'on répare.
- **Canal vers l'app.** Mac : `WKScriptMessageHandler` « notchy », et `callAsyncJavaScript` pour répondre. Windows : **aucune IPC** donnée à la page — une capability Tauri pour web.whatsapp.com en ferait une origine distante avec accès aux commandes. Le pont garde ses événements dans une boîte d'envoi et « sonne » en basculant un caractère invisible à la fin du titre ; Rust entend `on_document_title_changed` et vide la boîte avec `eval_with_callback`.
- **Navigation.** Seuls `web.whatsapp.com`, `whatsapp.com`, `whatsapp.net` (et `about:`, `blob:`, `data:`) restent dans la page ; un lien d'un message s'ouvre dans le navigateur. Micro et caméra refusés à la page.
- **Ce n'est pas un client officiel.** C'est de l'automatisation de WhatsApp Web ; Réglages le dit.
- Code : `WhatsAppWebController.swift`, `WhatsAppRules.swift` (pur, testé par `scripts/test-whatsapp-rules.sh`), `windows/src-tauri/src/whatsapp.rs`, et le jumeau Rust dans `message_proto.rs`. Le pont a ses propres tests, contre une fausse page : `scripts/test-whatsapp-bridge.sh`.

### Pièces jointes vers Ato

Comme dans la console d'agent : chaque fichier part d'abord vers `storageservice-api…/FileUpload/Upload?folder=19` (le dossier `Chat`), champs `file` et `contentType`, qui répond un `StorageObjectId` ; le message porte ensuite le texte et les fichiers dans `Attachments` (`StorageFileId`, `FileName`, `ContentType`, `SizeBytes`). 25 Mo au plus par fichier, comme la console. Un message vocal est un fichier audio parmi les autres.

### Messages vocaux reçus (Ato, Mattermost, WhatsApp)

Une carte de message vocal montre toujours le lecteur et, dessous, quelque chose à lire : le texte, qu'il s'écrit, que personne ne parle, ou un bouton pour réessayer. Rien d'autre n'est possible : la liste est fermée (`InboxAudio.Line` sur le Mac, `TranscriptLine` dans `core/voiceTranscript.ts`), et `scripts/test-voice-transcript.sh` tient les deux aux mêmes réponses.

- **Trouver l'audio.** Ce qu'annonce Ato ne suffit pas : l'aperçu d'un fichier est un texte (`[anexo] …`) dont la forme change. Notchy demande donc le message lui-même et prend son fichier audio s'il lui appartient bien.
- **WhatsApp.** La notification dit seulement qu'il y a un vocal. Le pont retrouve le message dans la page, dit sa durée et, dans un groupe, qui parle ; le son est demandé à la page au moment de l'écouter ou de l'écrire, parce que la clé qui le déchiffre est la sienne. WhatsApp n'est pas prévenu de l'écoute : ni « lu », ni micro bleu. Un vocal « à écouter une fois » ou une conversation verrouillée reste une ligne de texte. 32 Mo au plus.
- **Écrire le texte.** Celui du service d'abord, quand il en a un. Sinon il est écrit **sur l'ordinateur** : par le système sur le Mac, par le moteur livré avec l'app sous Windows et Linux (`windows/voice`, un modèle de 190 Mo téléchargé une fois). L'audio n'est envoyé nulle part.
- **Dans la langue parlée**, quelle que soit celle de l'app ou du système : un vocal en portugais s'écrit en portugais sur un Mac en anglais. Le Mac fait écouter l'audio à chaque langue de Notchy (portugais, espagnol, anglais) et garde la plus sûre d'elle ; une langue qui manque est téléchargée par le système, une fois, quand aucune de celles qui sont là n'est assez sûre (`SpokenLanguage.swift`). Le moteur de Windows et Linux reconnaît la langue lui-même, dans la première demi-minute ; pour un mot seul, où il hésite, il prend celle des derniers vocaux, sinon celle de l'app.

### Les messages arrivés pendant que Notchy n'écoutait pas

Une socket ne dit que ce qui se passe pendant qu'elle est ouverte : app fermée, ordinateur en veille ou réseau coupé, un message n'apparaissait jamais. Chaque service garde donc la date du dernier message dont il a parlé, et à chaque connexion Notchy demande ce qui est venu après.

- **Ce qui revient.** Au plus trois jours en arrière et les 30 plus récents, avec les mêmes règles que le direct (listes d'Ato cochées, canaux suivis, mentions). Seulement ce qui attend encore : ni lu, ni répondu ailleurs. Toutes les cartes entrent dans la liste, une seule s'annonce.
- **Ato.** Les conversations de vos listes où un client a écrit depuis, puis leurs messages. Les mentions internes et les alertes Reclame AQUI ne reviennent pas : la cloche de la console les garde. **Mattermost.** Les canaux où il s'est écrit quelque chose depuis, puis leurs messages. **WhatsApp.** Le pont attend que WhatsApp ait fini de livrer son retard, puis lit les conversations non lues ; les conversations en sourdine le restent.
- **Si la recherche échoue** (Ato, Mattermost), elle est refaite après 10 s, 1 min et 5 min. Tant qu'elle n'a pas abouti, elle reste due à la prochaine connexion, pour les trois services.
- **La première connexion d'un compte ne ramène rien** : l'historique n'est pas une nouvelle. Se déconnecter efface la date.
- **Sur le disque :** un identifiant de compte et deux dates par service, rien de ce qui a été dit. Mac : `MissedMessages.swift` ; Windows et Linux : `missed_proto.rs`, `missed.rs`. Les deux répondent aux mêmes cas, `tests/fixtures/missed-messages.json` (`scripts/test-missed-messages.sh` et `cargo test`).

### Les listes d'Ato qui sonnent

Le hub `SupportHub` diffuse tout l'espace de travail, et une file appartient à toute l'équipe : sans choix, chaque membre d'une équipe était averti des clients des autres dans **Pendentes**. Réglages → Ato propose donc les listes de la console, dans son ordre et avec ses noms, et chaque personne coche celles qui ouvrent une carte. Les définitions sont celles du `$filter` OData que la console applique à chaque vue :

| Liste | Quand une carte s'ouvre | Événement du hub |
|---|---|---|
| Minha caixa | le client écrit dans une conversation qui vous est attribuée, ou sans responsable et à laquelle vous répondiez (règle « engaged » de Notchy) | `onConversationUpdated` |
| Reclame AQUI | une notification de votre cloche : plainte nouvelle (17), retour en triage (19), délai menacé (20) ou dépassé (21), réplique du consommateur (23) | `onNotificationCreated` / `onNotificationUpdated` |
| Pendentes | le client écrit dans une conversation sans responsable, dans une file dont vous êtes membre | `onConversationUpdated` |
| Menções | un collègue vous cite dans une note interne ; la note vient de `OData/MessageMentions` | `onMentionCreated` |
| Acompanhando | le client écrit dans une conversation que vous suivez, quel qu'en soit le responsable ; la liste est chargée à la connexion puis tenue par `onConversationFollowersChanged` | `onConversationUpdated` |

Par défaut, seules **Minha caixa** et **Menções** sont cochées : ce qui est à vous, pas à votre équipe. Les cartes de mention et de Reclame AQUI n'ont pas de champ de réponse (une réponse partirait au client) ; Open ouvre la conversation dans la console. Les clés sont les mêmes sur les deux plateformes : `atoNotifyMine`, `atoNotifyPending`, `atoNotifyMentions`, `atoNotifyReclameAqui`, `atoNotifyFollowing` (Defaults sur le Mac, `settings.json` sous Windows). La règle est dans `AtoRules.views(of:…)` et `ato_views`, testées par `scripts/test-ato-rules.sh` et `cargo test`.

### Une notification se range d'elle-même

Une carte est une chose à régler, et on la règle souvent ailleurs que dans Notchy : dans la console d'Ato, dans l'app Mattermost, au téléphone. Deux façons de la ranger sans y répondre ici :

- **La croix au bout de chaque ligne de la liste.** Marque le message lu et le retire de la liste (`MessageRow` sur le Mac, `views/messages.ts` sous Windows ; `MessageInbox.markRead(id)` / `State.dismissMessage`). Pour une réponse faite de vive voix, ou une notification dont on n'a plus besoin.
- **Notchy le voit tout seul**, comme la notification de WhatsApp disparaît une fois la conversation traitée :

| Source | Ce qui range la carte | D'où Notchy le sait |
|---|---|---|
| Ato | vous — ou un collègue — avez répondu au client depuis la console ; ou la conversation a été fermée ou archivée | `onConversationUpdated` dont `lastMessageSenderType` est un agent (2), ou `statusType` fermé/archivé (4, 5). Pas le bot, l'IA ni le système : une réponse automatique hors horaires laisse le client en attente. Pas non plus une simple réattribution. Règle `AtoRules.settles` / `ato_settles`, testée. |
| Ato | vous avez **ouvert** la conversation dans la console sans encore répondre | le hub ne le dit pas. La console fait `POST /Conversations/{id}/read` à l'ouverture, qui tamponne `LastReadOnUtc` sur votre `ConversationAgentState` — l'entité que son propre filtre « non lues » interroge (`AgentStates/any(s: s/AgentId eq … and s/UnreadCount gt 0)`), et dont son badge de non-lues fait lui-même le tour toutes les minutes. Notchy demande `OData/ConversationAgentStates?$filter=(AgentId eq …) and (ConversationId eq … or …) and LastReadOnUtc ne null&$select=ConversationId,LastReadOnUtc` toutes les 30 s, **seulement tant qu'un message d'Ato attend** (25 conversations au plus par question), et range ce qui a été lu après son arrivée. Mac : `AtoClient.clearWhatWasRead` ; Windows : `island/messages.ts` → commande `ato_read_states`. |
| Mattermost | vous avez répondu depuis l'app ou un autre appareil | votre propre `posted` sur le canal, qui arrive sur la même socket |
| Mattermost | vous avez ouvert le canal sur un autre appareil | `channel_viewed` (`data.channel_id`), ou `multiple_channels_viewed` (`data.channel_times`) sur les serveurs récents |
| WhatsApp | vous avez ouvert la conversation sur le téléphone ou dans l'app WhatsApp | le pont surveille, dans la liste des conversations de la page cachée, la ligne de chaque conversation annoncée : le compteur de non-lus (`span[aria-label]` dont le texte, ou le début du libellé, est un nombre — le libellé est localisé) disparaît. Événement `settled`, avec le nom de la conversation tel que ses notifications l'ont donné (`conversationID`). Seulement si le compteur a d'abord été **vu** : un sélecteur que WhatsApp a changé depuis ne range rien plutôt que tout, et une ligne sortie de la liste virtualisée n'est pas « lue ». |
| WhatsApp | vous avez répondu depuis le téléphone ou l'app WhatsApp | la même ligne : son aperçu devient notre propre message, avec sa coche (`data-icon` `msg-time` / `msg-check` / `msg-dblcheck`), après avoir été vu sans. Même événement `settled`. Une réponse envoyée depuis Notchy produit le même événement, sans effet : la carte était déjà rangée. La page reste un onglet en arrière-plan pour WhatsApp — la liste est lue, jamais touchée, et aucun accusé de lecture ne part. Mac : `WhatsAppWebController` → `MessageInbox.markRead(conversation:from:)` ; Windows : `whatsapp.rs` → `messages::emit_settled`. Décodage dans `WhatsAppRules.event` / `whatsapp_event`, testés. |

Dans tous les cas la carte se range par `MessageInbox.markRead(conversation:from:through:)` (Mac) et `State.markConversationRead` (Windows) : tout ce qui attend de cette conversation, et seulement ce qui est arrivé avant l'heure de lecture quand le service la donne. Les cartes de mention et de Reclame AQUI n'ont pas de conversation à laquelle répondre et ne sont pas concernées : la croix, ou Open.

## 6quater. Agenda (le panneau commercial d'Actuar)

Un onglet de l'île avec les réunions du jour de la personne connectée, lues dans l'Agenda du panneau commercial (`dash-comercial.pages.dev/agenda`, Onboarding et Backoffice), et un rappel qui ouvre l'île avant chacune.

- **Compte.** Celui d'Actuar que garde déjà Ato : le panneau se connecte avec le même e-mail et le même condensat `md5(e-mail + mot de passe)`. Mais avec son propre `AppSource` (`Actuar,FacilFit,Ediz`), donc dans une paire de jetons à lui (`AgendaTokenStore`, clés `agenda-token` sous Windows) : deux clients qui rafraîchissent depuis le même `TokenId` s'invalideraient l'un l'autre. Mêmes garde-fous qu'Ato : une connexion complète par minute au plus, pas de nouvel essai d'un mot de passe refusé tant qu'il ne change pas.
- **Lecture.** Une passerelle façon PostgREST : `POST https://query-gateway.actuar.group/rest/v1/rpc/<nom>` avec le jeton en `Bearer`. `get_current_organization_context` donne le `person_id`, puis les deux listes que lit l'Agenda du panneau, filtrées sur la personne comme le bouton « Eu » : `get_onboarding_board_cards_v1` et `get_backoffice_cases`, paginées. Toutes les dix minutes tant que l'Agenda est allumée, au réveil, juste après minuit et à l'ouverture de l'onglet — le panneau, lui, relit chaque minute.
- **La règle.** Une réunion est à toi aujourd'hui quand sa tentative *effective* (`isEffective`) commence aujourd'hui et que le responsable de la réunion est toi ; les autres tentatives sont l'historique (« remarcada ») et ne s'affichent pas. Le processus est celui de l'étape (`contact` = Backoffice, le reste = Onboarding), pas de la liste. Le titre est `customer_name` sans le code de cas (« GM3941 »), qui devient la puce. Vérifié contre ce que l'Agenda dessinait le 2026-11-19 : `tests/fixtures/agenda/`, noms et identifiants remplacés.
- **Le rappel.** Une seule échéance, sur l'horloge murale, pour la prochaine réunion (15 minutes avant par défaut : 5, 10, 15, 30 ou 60 au choix). Si la dernière lecture a plus de deux minutes, on relit d'abord, pour ne pas annoncer une réunion annulée ou déplacée. Chaque tentative n'est annoncée qu'une fois par jour, même après un redémarrage. Les deux processus sont toujours listés ; Réglages choisit lesquels ouvrent l'île.
- **La lumière du rappel.** Une lumière ambre autour de l'island et sur tout le bord où elle est, le temps que la carte du rappel reste ouverte (`MessageLight.meetingDue`) : elle clignote ou reste fixe au choix (Réglages → Integrations → Agenda, `agendaLight` et `agendaLightBlinks`, allumée et clignotante par défaut), et s'éteint en 0,9 s quand la carte se referme ou quand la réunion commence. Fixe avec « Réduire les animations ». Mac seulement pour l'instant (IC-G44).
- **Rien ne tourne** tant que l'Agenda est éteinte (c'est le cas par défaut : c'est un outil Actuar). Entre deux lectures, rien qu'une échéance.
- Code : `AgendaRules.swift` (pur, testé par `scripts/test-agenda-rules.sh`), `AgendaClient.swift`, `AgendaView.swift`, et sous Windows `agenda_proto.rs` (le jumeau, mêmes fixtures), `agenda.rs`, `windows/src/core/agendaRules.ts` (l'horloge, testée sous Node), `windows/src/island/agenda.ts`, `windows/src/views/agenda.ts`.

---

## 6quinquies. Les services sur le téléphone (iPhone)

Le téléphone jumelé montre les mêmes connexions que l'island, si on l'a permis : Réglages → General → Phone, un interrupteur par chose, tous coupés par défaut (« Show my messages on the phone », « Let the phone reply to my messages », « Show what is playing on the phone… », « Show today's Agenda on the phone »). Le protocole est dans `docs/PHONE_LINK.md`.

- **Chaque service a son propre Mochi, celui de sa pastille.** La ligne `pills` donne son nom et sa couleur (`PillCatalog`), le personnage choisi pour la pastille, son état, s'il dort (`PillPresence`) et si son service répond. Le téléphone le dessine avec les règles de l'island, compilées telles quelles (`PillPresence.swift`, `AtoBotView.swift`) : endormi seulement s'il n'a rien à dire, pâli tant que le service est injoignable, et Ato en Ato.
- **L'island du téléphone montre ce que montre l'Accueil du Mac** (ligne `home`) : le lecteur, un message avec le Mochi de son service, ou le service en focus au repos. Une demande d'autorisation ou une question passent devant, et un agent au travail passe devant un service qui n'a rien à montrer.
- **Répondre** : seulement sur un appui sur la flèche. Le Mac envoie, par `MessageInbox.reply`, comme sa propre boîte de réponse ; jamais le téléphone. Un brouillon appartient à son message : si un autre message prend l'Accueil pendant la frappe, la carte reste, et le texte ne change jamais de destinataire. Une réponse trop longue est refusée entière, jamais coupée. Si le lien tombe avant la confirmation, le téléphone le dit et garde le texte ; un second appui repart sous le même identifiant, et le Mac, qui s'en souvient, ne l'envoie qu'une fois.
- Ouvrir un message sur le téléphone le marque lu dans Notchy, sur le Mac (comme la croix de sa ligne), et rien d'autre : ni Mattermost, ni Ato, ni WhatsApp n'en savent rien.
- Android : pas encore.

## 7. Permissions macOS demandées (récapitulatif pour Louis)

| Permission | Pourquoi | Quand |
|---|---|---|
| Automatisation → Mail | envoyer les mails | premier envoi |
| Automatisation → Terminal / iTerm / navigateur | sauter au bon onglet, lire l'URL | première utilisation |
| Enregistrement de l'écran | capturer la fenêtre attrapée | première attache |
| Micro + Reconnaissance vocale (optionnel) | dictée | premier clic sur le micro |

Aucune permission Accessibilité nécessaire.


