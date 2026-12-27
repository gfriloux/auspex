## Plan : Une réponse sans `result` valide est un poll échoué (#17)

**Type :** bug
**Objectif :** une réponse HTTP 200 sans `error` dont `result` n'est pas un tableau ne
doit plus vider la liste en `live`. Elle est traitée comme un poll échoué : dernier état
connu conservé, statut `error` (DESIGN.md invariant 7).
**Pourquoi :** depuis #9, un problème dont le trigger est absent de `trigger.get` est
écarté. Une réponse `trigger.get` sans `result` donne une map vide, tous les problèmes
tombent, le badge passe au vert. Un widget de supervision ne doit pas échouer vers « RAS ».
**Étage(s) :** `model` (prédicat pur), service `src/view/Zabbix.qml`, `doc`

### Périmètre

- In : contrôle de `result` sur les deux appels (`problem.get`, `trigger.get`) ; test du
  service ; DESIGN.md (invariants 4 et 7).
- Out : scénario dédié dans `scripts/zabbix-mock.py`, version, changelog.

`problem.get` est inclus alors que l'issue ne cite que `trigger.get` : c'est le même
défaut (pas de `result` → liste vide → vert en `live`), au même endroit, et l'audit de
phase 0 montre qu'un `result` objet y bloque le service (`_busy` jamais relâché).

### Décisions techniques

1. **`result` non-tableau = poll échoué.** `*.get` sans `countOutput` ni `preservekeys`
   renvoie toujours un tableau (doc API Zabbix 7.0, « Return values » de `problem.get` et
   `trigger.get`). Tout autre type n'est pas une réponse Zabbix : on ne l'interprète pas.
2. **Tableau vide de `trigger.get` alors que `problem.get` a renvoyé des problèmes =
   réponse valide.** C'est exactement le cas de #8 quand tous les problèmes restants
   viennent de triggers désactivés : `trigger.get(monitored: true)` répond `[]`, et c'est
   la vérité de Zabbix. Le traiter en erreur laisserait le widget en `error` permanent avec
   des problèmes périmés, soit le bug #8 en pire. L'invariant 1 (« l'API fait foi »)
   tranche : `[]` vide la liste, en `live`. On ne peut pas distinguer ce cas d'un `[]`
   renvoyé à tort sans un appel de plus ; un `[]` à tort serait un bug serveur, pas une
   réponse malformée.
3. **Prédicat dans le model, décision dans le service.** `Model.hasResultArray(res)` est
   pur et testé en ligne ; `Zabbix.qml` appelle `_fail` comme pour un JSON illisible.
   `parseProblems` / `parseTriggers` gardent leur tolérance : pas de changement de golden.
4. **Corps `null`.** `_parse` rendait `null` pour signaler un JSON illisible ; un corps
   `null` (JSON valide) prenait donc ce chemin sans que `_fail` soit appelé, et le service
   restait en `polling`, `_busy` à `true`, sans plus jamais poller. `_parse` rend maintenant
   `undefined` en cas d'échec ; `null` arrive au contrôle de `result`.
5. **Message :** « Réponse Zabbix invalide (result absent) », statut `error`.

### Fichiers touchés
- [x] `tests/tst_service.qml` (nouveau : service piloté sans réseau)
- [x] `tests/tst_model.qml` (`hasResultArray`)
- [x] `src/model/problems.js` (`hasResultArray`)
- [x] `src/view/Zabbix.qml` (`_onProblems`, `_onTriggers`)
- [x] `DESIGN.md` (invariant 4 : règle de #9 ; invariant 7 : réponse sans `result`)

### Étapes atomiques

#### Étape 1 : Plan + test de régression
**Description :** `tests/tst_service.qml` instancie `Zabbix.qml` non configuré (aucun
timer, aucune requête) et appelle `_onProblems` / `_onTriggers` avec des corps figés. Les
cas malformés échouent sur `main` ; ils sont marqués `expectFail` pour que le commit passe
les portes seul, le correctif retire la marque.
**Vérification :** `just ci` ; les 12 cas sortent en `XFAIL`.
**Commit :** `test(view): reproduce all-clear on malformed trigger.get result (#17)`

#### Étape 2 : Correctif + doc
**Description :** `hasResultArray` dans le model, contrôle dans les deux handlers,
`expectFail` retiré, DESIGN.md mis à jour.
**Vérification :** `just ci` ; les 12 cas passent ; goldens inchangés.
**Commit :** `fix(view): treat a non-array result as a failed poll (#17)`

### Portes de qualité
- [x] `just ci` passe
- [x] Goldens inchangés
- [x] Doc synchronisée (même commit)
- [x] Commits atomiques sur une branche dédiée
