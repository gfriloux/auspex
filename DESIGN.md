# DESIGN.md — auspex

> Ce document définit l'esprit, la structure et les **invariants** d'auspex.
> Avant d'ajouter quoi que ce soit, vérifie que ça s'inscrit ici. Si ce n'est pas
> le cas, la réponse est non.

---

## Ce qu'est auspex

auspex est un **widget de supervision Zabbix** pour la barre de bureau
**Quickshell / DankMaterialShell** (Material 3, thème Catppuccin Mocha). Une icône
dans la barre affiche un **badge d'état** (compteur de problèmes + couleur de la
sévérité la plus haute) ; au clic, un **popup cockpit** ancré sous l'icône liste les
problèmes actifs. auspex **notifie** à l'apparition d'un nouveau problème.

C'est un **Nagstamon repensé en plugin DMS natif, orienté Zabbix**. Là où le support
Zabbix de Nagstamon est « expérimental », auspex en fait un citoyen de première classe.

La source de vérité est l'**API JSON-RPC de Zabbix 7.0**. auspex ne parle qu'à cette
API, en **HTTP**, et **rien n'est à installer côté serveur** (contrairement à ZbxDsktp
qui pousse en UDP depuis un *media type*). Le rafraîchissement se fait par **polling**
(re-query périodique). En v1, auspex est en **lecture seule** : il lit l'état, il ne le
mute pas.

auspex est une **surface de supervision** au-dessus de Zabbix. Ce qu'on fait ensuite
d'un problème (ouvrir le host en SSH, ouvrir le graph dans le frontend) est de la
**configuration/délégation**, pas du design : ce document n'en détaille pas le rendu.

Ce n'est **pas** :

- Un serveur ni un agent Zabbix. auspex ne collecte pas de métriques, ne déclenche pas
  de triggers, ne remplace pas le frontend. Il **observe** l'état exposé par l'API.
- Un moteur d'alerting côté serveur. La détection des problèmes est le travail de
  Zabbix ; auspex reflète le résultat et prévient localement.
- Un client d'action (en v1). Acquitter / fermer / commenter un problème via l'API sont
  hors périmètre v1 — cap futur, cf. invariant *lecture seule (v1)* ci-dessous.

Aujourd'hui une seule instance Zabbix est configurée, mais rien dans le modèle ne le
suppose : voir l'invariant *agnostique à l'instance* ci-dessous.

---

## Le pipeline — trois étages

auspex est une transformation à trois étages. Chaque étage a un contrat clair et est
**indépendamment testable**. Rien ne traverse un étage qui ne devrait pas : la réponse
brute de l'API n'entre pas dans la vue, le QML ne construit jamais de requête JSON-RPC
lui-même.

```
  API Zabbix 7.0                                        popup Quickshell
      │                                                        ▲
      ▼                                                        │
  ┌────────┐        ┌─────────────┐        ┌──────────────────┐
  │ query  │  ───▶  │ model       │  ───▶  │ view             │
  │ (RPC)  │        │ (problèmes) │        │ (QML / Material) │
  └────────┘        └─────────────┘        └──────────────────┘
```

### 1. `query` — construction JSON-RPC

Construit les **corps de requêtes JSON-RPC** Zabbix (`problem.get`, `event.get`,
`trigger.get`, `host.get`…) — des fonctions **pures** : `method` + `params`, **sans
aucun secret**. Ne connaît ni le réseau ni la présentation. L'exécution HTTP est le
travail du **service** (`Zabbix.qml`), pas de cette couche.

> **L'auth vit dans un header, pas dans le corps.** Zabbix 7.0 déprécie le paramètre
> `auth` du corps JSON-RPC : l'authentification passe par le header HTTP
> `Authorization: Bearer <token>`, injecté par le service. Conséquence directe : les
> corps construits par `query` (et donc les **fixtures golden**) ne contiennent jamais
> de token — committables sans risque.

### 2. `model` — modèle de domaine

Transforme les réponses Zabbix en **modèle de problèmes** : host, nom du trigger,
sévérité (0–5), ancienneté (depuis `clock`), état d'acquittement, suppression. Tient
l'état applicatif : `problems` (liste courante), `worstSeverity`, `counts` (par
sévérité), `connectionStatus`, `lastPollAt`, et le **delta** entre deux polls (nouveaux
problèmes / problèmes résolus) qui alimente les notifications. **Pur et testable** :
mêmes réponses Zabbix → même modèle (cf. golden tests, PROCEDURE_PLANS.md).

### 3. `view` — rendu Quickshell

QML / Qt Quick. Consomme le modèle, ne construit ni n'exécute jamais de requête en
direct. Porte le système visuel ci-dessous, en réutilisant les composants Material 3 de
DankMaterialShell.

### Implémentation

auspex est un **plugin DankMaterialShell** (`plugin.json` à la racine + `src/`),
installé dans `~/.config/DankMaterialShell/plugins/Auspex/`. Il hérite du thème
(Catppuccin Mocha) et des composants Material 3 de DMS.

- `query` → `src/query/queries.js` : builders de corps JSON-RPC (`problem.get`,
  `trigger.get`, `host.get`…), fonctions pures. Exécutés par `src/view/Zabbix.qml`
  (service : HTTP `POST` vers `api_jsonrpc.php` en `XMLHttpRequest`, header
  `Authorization: Bearer`, gestion d'erreur/timeout). Le transport garde le token **dans le
  processus** : il ne transite ni par une ligne de commande ni par un fichier. Corollaire :
  le certificat TLS de l'instance doit être approuvé par le magasin système — QML n'offre
  aucun moyen de sauter la vérification, et auspex n'en simule pas.
- `model` → `src/model/problems.js` (`hasResultArray`, `parseProblems`, `parseTriggers` = map
  triggerid→host, `joinProblems`, `worstSeverity`, `countsBySeverity`, `diffProblems`
  pour le delta) + `format.js` (`relativeTime`, `severityLabel`) — ces helpers de
  présentation restent **hors du modèle golden** (dérivables / dépendants de « maintenant »).
  Pur, testé par goldens + inline (`tests/`, `just test` / `just bless`).
- `view` → `src/view/` : `AuspexWidget` (barre + badge), `Cockpit` (popout : en-tête
  état de connexion, liste des problèmes, filtres sévérité, états vide/erreur/chargement),
  `Settings` (config : URL de l'instance, token, intervalle de poll, filtres). Thème = DMS.

---

## Invariants du domaine

1. **L'API Zabbix fait foi ; rien côté serveur.** Toute donnée affichée vient de l'API
   JSON-RPC (pas de cache parallèle persistant). auspex n'exige **aucune** configuration
   côté serveur Zabbix (pas de *media type*, pas de script d'alerte) : un simple accès
   API suffit.
2. **Lecture seule (v1).** auspex lit l'état (`*.get`), il ne le mute pas. Acquitter,
   fermer, commenter (`event.acknowledge`) sont **hors périmètre v1** — un cap futur qui
   ne doit pas être peint dans un coin, mais qui n'est pas construit. Toute écriture sera
   un PLAN dédié.
3. **Cible Zabbix 7.0, auth Bearer, utilisateur read-only.** Endpoint
   `POST <url>/api_jsonrpc.php`, `Content-Type: application/json`, `jsonrpc: "2.0"`.
   Authentification par **API token** (header `Authorization: Bearer`), rattaché à un
   utilisateur Zabbix en **rôle lecture seule**. Le token est un secret : il vit dans la
   config/le service, **jamais** dans les couches `query`/`model` ni dans les fixtures.
4. **Le problème est l'unité, pas l'événement brut.** Le modèle raisonne en **problèmes
   actifs** (`problem.get`) : un host, un trigger, une sévérité, une ancienneté, un état
   d'ack. L'événement brut Zabbix est un détail de la couche `query`, pas du domaine.
   Un problème dont le trigger n'est **pas supervisé** (trigger ou host désactivé, trigger
   supprimé : absent de la réponse `trigger.get(monitored)`) est **masqué** — Zabbix ne le
   résoudra jamais, il ne ferait que s'accumuler.
5. **Mapping de sévérité figé.** Les sévérités Zabbix 0–5 (*not classified, information,
   warning, average, high, disaster*) pilotent couleur et tri. Le mapping vers la palette
   est un invariant visuel (ci-dessous). La couleur du badge = **sévérité active la plus
   haute**.
6. **Agnostique à l'instance.** auspex ne modélise pas les instances comme des entités de
   premier plan : une instance Zabbix n'est qu'une **facette** (URL + token + filtres).
   Mono ou multi-instance se modélisent sans traitement spécial — une future vue
   multi-instance (badges séparés, agrégation) sera un PLAN si le besoin émerge.
7. **Best-effort sur la connexion.** L'état de connexion (`live | polling | error |
   unauthorized`) est *observé*. Une API indisponible, lente ou un token invalide
   **dégrade l'affichage** (dernier état connu + bandeau d'erreur), ne fait **jamais**
   planter le widget. Une réponse HTTP 200 sans `error` dont le `result` n'est **pas un
   tableau** (absent, `null`, autre type) est un **poll échoué**, jamais « aucun
   problème » : auspex n'échoue pas vers le vert. Un tableau **vide** reste une réponse
   valide, y compris pour `trigger.get` quand `problem.get` a renvoyé des problèmes : tous
   leurs triggers sont alors hors supervision (invariant 4) et l'API fait foi (invariant 1).
8. **Déterminisme de la couche données.** `query` + `model` sont déterministes pour un
   jeu de réponses Zabbix figé — c'est ce qui rend les golden tests possibles. Le delta
   (nouveaux/résolus) est une fonction pure de (état précédent, état courant).

---

## Système visuel

Hérité de DankMaterialShell (Material 3, Catppuccin Mocha) et aligné sur astropath. Les
**valeurs durables** (palette, mapping de sévérité, typo, formes) sont figées ci-dessous.

> **Direction visuelle figée : C — cockpit / radar.** Arrêtée par le handoff design
> mené après v0.1.0 (forme du modèle gelée). Le prototype HTML retenu vit dans
> `tmp/design_handoff_auspex/result/Auspex.dc.html` (non commité, détail pixel-perfect) ;
> les valeurs durables sont recopiées ci-dessous pour survivre.

### Palette — Catppuccin Mocha

| Rôle | Hex |
|---|---|
| Fond / base | `#1e1e2e` |
| Mantle | `#181825` |
| Crust | `#11111b` |
| Conteneur surélevé | `#313244` |
| Conteneur le plus haut | `#45475a` |
| Outline / séparateurs | `#6c7086` |
| Texte | `#cdd6f4` |
| Texte secondaire | `#a6adc8` |
| **Accent primaire — Mauve** | `#cba6f7` |
| Accent secondaire — Lavender | `#b4befe` |
| Succès / RAS / live — Green | `#a6e3a1` |
| Info — Blue | `#89b4fa` |
| Warning — Yellow | `#f9e2af` |
| Average — Peach | `#fab387` |
| High — Maroon | `#eba0ac` |
| Disaster / erreur — Red | `#f38ba8` |
| Accent froid — Teal | `#94e2d5` |

Mauve **avec parcimonie** : focus, sélection, éléments actifs. Jamais en aplat massif.

### Mapping couleur des sévérités (impératif)

Le pilier visuel d'auspex. Escalade monotone du calme (vert) au critique (rouge) :

| # | Sévérité Zabbix | Couleur | Hex |
|---|---|---|---|
| — | *aucun problème (RAS)* | Green | `#a6e3a1` |
| 0 | Not classified | Overlay | `#6c7086` |
| 1 | Information | Blue | `#89b4fa` |
| 2 | Warning | Yellow | `#f9e2af` |
| 3 | Average | Peach | `#fab387` |
| 4 | High | Maroon | `#eba0ac` |
| 5 | Disaster | Red | `#f38ba8` |

Le **badge de la barre** prend la couleur de la sévérité active la plus haute (vert si
aucun problème). Chip de sévérité dans la liste = `background: rgba(couleur, 0.16)` +
`color: couleur`.

### Formes & profondeur

- Rayon principal **12px** (cartes, popup) ; 6–10px pour chips/petits boutons ; 14px barre.
- Profondeur par **empilement de surfaces**, pas d'ombres dures. Seule ombre :
  `0 16px 48px rgba(0,0,0,.5)` sous le popup. Blur de fond : `blur(18px)`.
- **Séparateurs de liste** : filet 1px en **dégradé** (fondu aux deux bords), teinte
  `outline`. S'efface autour de la ligne active/survolée pour ne jamais la trancher.
- Typo : **Inter** (UI), **JetBrains Mono** (compteurs/heures/host), **Material Symbols
  Rounded** (icônes, fill 0).

### Surfaces translucides & animations

- Fond popup : `rgba(30,30,46,.94)` + `backdrop-filter: blur(18px)`.
- Bandeaux en-tête / pied : `rgba(24,24,37,.55–.6)`. Hover de ligne : `rgba(69,71,90,.42)`.
- Tint d'accent (focus, sélection, filtre actif) : Mauve `rgba(203,166,247,.14)`, bord
  `rgba(203,166,247,.55)`.
- Animations : `popIn` .18s (ouverture popup) · `fadeUp` .4s stagger 55ms×index (items) ·
  `livedot` 2s (point live) · `spin` .8s (poll) · `pulse` 1.8s (badge nouveau problème,
  couleur = sévérité) · `shimmer` 1.4s (skeleton de chargement) · transition largeur .5s
  (barre de résumé).

### Direction visuelle — C (cockpit / radar)

Un mini-tableau de supervision. Layout de référence (le prototype HTML détaille le
pixel-perfect) :

- **Popup large** (≥ ~680px ; la liste minimale v0.2.0 est à 820px). L'environnement cible
  a des **noms d'hôtes longs (~40 caractères)** et des descriptions de trigger longues : la
  largeur doit les accueillir. Rendu **tabulaire aligné** : la colonne host s'**auto-ajuste
  au nom le plus long** de la liste (mesure `TextMetrics`, bornée), sévérité et âge en
  largeur fixe, description au reste — toutes les lignes partagent les mêmes colonnes.
  Rayon 12, fond translucide + blur, ombre unique sous le popup.
- **En-tête télémétrie** (fond `rgba(24,24,37,.6)`) :
  - Ligne 1 : cog `radar` Mauve, wordmark `AUSPEX` (mono 12px/700, letter-spacing .16em),
    `// telemetry` (mono, discret), puis à droite l'**état de connexion** (point + libellé
    `LIVE` / `poll 30 s`) et le bouton **refresh** (tourne pendant le poll).
  - **Barre de résumé** : grand compteur total (mono 20px) + barre segmentée 12px
    (`counts` par sévérité, largeur ∝ compte, couleur = sévérité, transition douce). L'état
    global se lit d'un regard — c'est la signature de la direction C.
  - **Légende** : une entrée par sévérité (carré 8px + label + compteur) ; opacité 0.4 si
    compte nul. La légende est **cliquable** et sert de filtre par sévérité.
- **Liste** (scroll interne) : lignes ~50px. De gauche à droite : **point de sévérité**
  (9px, couleur = sévérité, halo `0 0 0 4px rgba(couleur,.16)`), **host** (mono, ancré,
  min 66px), **trigger** (ellipsé, flex), icônes d'état (`task_alt` si acquitté,
  `notifications_off` si supprimé), **chip de sévérité**, **âge** (mono, aligné à droite).
  Une ligne **acquittée ou supprimée** est atténuée (texte `#7f849c`). Au survol, une
  **rangée de quick-links** apparaît à droite (fondu) : `open_in_new` (frontend Zabbix),
  `terminal` (SSH host), `show_chart` (graph) — délégation sortante, **non-mutante**
  (compatible lecture seule v1).

> **Note d'implémentation (v0.3.0, complétée v0.5.0).** Le **filtre par sévérité** de la
> légende est **côté vue** (masque/affiche les lignes localement) : il ne repasse pas par le
> service ni la couche données déterministe, et n'affecte ni la barre de résumé ni le badge,
> qui reflètent toujours l'état réel.
>
> **Quick-links (v0.5.0)** : livrés pour le **frontend web** (page du problème via
> `tr_events.php?triggerid&eventid`, page du host via `zabbix.php?action=problem.view`), par
> **templates d'URL configurables** (placeholders `{base}{hostid}{triggerid}{eventid}`, base
> dérivée de l'URL d'API ; template vide = lien masqué). Ouverture via `Qt.openUrlExternally`,
> **non-mutant**. Le modèle expose `triggerid`+`hostid` pour ça. **SSH host** (résolution
> d'adresse/terminal) et **graphe** (appels API supplémentaires + choix du graphe) restent
> **reportés** à un plan dédié — rien de mutant n'est ajouté en attendant.
- **Pied** : rappel des appels (`problem.get · trigger.get`) et cadence
  (`last poll 12 s · next in 18 s`).

Tri par défaut : **sévérité décroissante, puis âge**.

### Widget de barre (états)

Pièce ~38px, fond `rgba(24,24,37,.92)`, bord `#313244`, rayon 14, icône `radar`.

- **Problèmes actifs** : boîte d'icône tintée de la **couleur de la pire sévérité**,
  **badge** rond de cette couleur portant le compteur ; à l'apparition d'un **nouveau**
  problème, anneau `pulse`.
- **RAS** : icône Green discrète (`rgba(166,227,161,.1)`), **pas de badge**, petit point
  live vert. Se lit d'un coup d'œil comme « tout va bien ».

### États annexes

- **Vide / zen** : icône `shield` 62px `rgba(166,227,161,.28)`, titre
  « Aucun signal hostile. », sous-texte « Tous les systèmes nominaux. Balayage actif… ».
- **Chargement (1er poll)** : en-tête en `polling` (spinner + `problem.get…`), corps en
  **skeleton** shimmer (barre de sévérité + lignes grises).
- **Erreur** : bandeau rouge `rgba(243,139,168,.08)` bord `rgba(243,139,168,.3)`, icône
  `error`, « Zabbix injoignable — nouvelle tentative dans 30 s. Affichage du dernier état
  connu. », bouton **Réessayer**. **Token refusé** (`unauthorized`) : même style, icône
  `lock`, « Vérifier l'API token (utilisateur read-only) ». Bouton refresh toujours présent.
- **Notification desktop** : carte tintée de la sévérité, icône, titre `host · trigger`,
  sous-titre `sévérité · âge`. Regroupement si plusieurs `added` d'un coup
  (« 3 nouveaux problèmes · 1 Disaster · 2 High »). Déclenchée **uniquement** sur le delta
  `added`, jamais de re-notification d'un problème déjà connu.

> **Note d'implémentation (v0.4.0).** Émission via `notify-send` (→ daemon de notifications
> DMS qui rend la carte) avec `Quickshell.execDetached` — voie idiomatique DMS. Le **service**
> calcule le delta (`diffProblems`) et émet un signal `problemsAppeared(added)` ; la **vue**
> fait les effets de bord (notif + pulse), le service ne connaît ni notify-send ni animation.
> Le **premier poll établit la baseline sans notifier** (pas de salve au démarrage). Réglages :
> **activation** (le toggle ne coupe **que** la notif desktop, pas le pulse) et **seuil de
> sévérité** (filtre notif **et** pulse). L'urgence `notify-send` passe en `critical` si le lot
> contient High/Disaster.

---

## Clin d'œil Adeptus Mechanicus

Subtil, jamais kitsch. Un *auspex* est le scanner de détection de menaces du 40k :
vocabulaire « balayage / signal / contact », un seul cog dans l'en-tête, état vide
« Aucun signal hostile. ». C'est un assaisonnement, pas un thème.
