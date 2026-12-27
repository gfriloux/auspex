# Phase 0 — Audit avant code (plan issue-17)

**Base :** `origin/main` = `6d00d51`, working tree propre, branche
`fix/trigger-get-malformed-result`.

**Commande prescrite :** `nix develop --command just ci`, lancée gate par gate.

| Gate | Résultat sur `main` |
|---|---|
| `just fmt-check` | code de sortie 0 |
| `just lint` | code de sortie 0 ; 271 lignes « warning » affichées (imports `qs.*` / `Quickshell` non résolus hors DMS). Référence pour la comparaison après changement. |
| `just test` | `Totals: 31 passed, 0 failed, 0 skipped` |

**Défaut reproduit** (avant correctif, `tests/tst_service.qml` sans `expectFail`) :

- `trigger.get` en HTTP 200 sans `error`, `result` absent / `null` / objet / chaîne /
  booléen, ou corps `null` : le service passe en `live` avec une liste vide alors qu'un
  problème High était affiché (6 cas sur 6).
- Même défaut sur `problem.get` (5 cas sur 6). Le 6e, `result` objet, est pire : exception
  non rattrapée dans `parseProblems` (`.map` sur un objet), donc `_busy` reste à `true`
  et le service ne poll plus jamais.
