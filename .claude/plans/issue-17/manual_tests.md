# Tests manuels — plan issue-17

Le chemin corrigé est couvert par `tests/tst_service.qml` (handlers appelés avec un corps
figé). Reste hors automatisation, faute de scénario dans `scripts/zabbix-mock.py` :

- [ ] Avec un mock ou un proxy qui répond `{"jsonrpc":"2.0","id":1}` à `trigger.get` alors
  que `problem.get` renvoie des problèmes : le cockpit garde la liste précédente, affiche le
  bandeau d'erreur « Réponse Zabbix invalide (result absent) », et le badge garde sa couleur.
- [ ] Au poll suivant, avec une réponse normale : retour en `LIVE`, pas de notification pour
  les problèmes déjà connus.
- [ ] Instance réelle, un seul problème ouvert dont le trigger est désactivé : la liste se
  vide en `LIVE` (pas de bandeau d'erreur).
