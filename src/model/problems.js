.pragma library

// Transforms du modèle de problèmes. Fonctions PURES : mêmes réponses Zabbix → même
// modèle de domaine (cf. golden tests). Entrée = réponse JSON-RPC déjà parsée ; sortie =
// modèle auspex. Zabbix renvoie tous les scalaires en chaînes : la normalisation
// (int / bool) est faite ici, une bonne fois.

function bool(s) {
    return s === "1" || s === 1 || s === true;
}

// Réponse JSON-RPC → erreur applicative ou null. Zabbix renvoie
// { error: { code, message, data } }. `unauthorized` distingue un token/permission
// refusé (→ connectionStatus 'unauthorized') d'une erreur générique.
function rpcError(res) {
    if (!res || !res.error)
        return null;
    var e = res.error;
    var msg = [e.message, e.data].filter(function (x) {
        return x;
    }).join(" ").trim();
    if (!msg)
        msg = "Erreur JSON-RPC " + (e.code !== undefined ? e.code : "");
    return {
        "message": msg,
        "unauthorized": /authori|re-login|session terminated|access denied|permission den|not permitted/i.test(msg)
    };
}

// Une réponse `*.get` valide porte un TABLEAU dans `result` (éventuellement vide). Absent,
// null ou d'un autre type, ce n'est pas une réponse Zabbix : le service la traite comme un
// poll échoué plutôt que comme « aucun problème » (#17, DESIGN inv. 7).
function hasResultArray(res) {
    return !!res && Array.isArray(res.result);
}

// Réponse problem.get → problèmes partiels (sans host, à joindre). Conserve l'ordre
// renvoyé par Zabbix (tri déterministe côté query). objectid = triggerid.
function parseProblems(res) {
    var rows = (res && res.result) || [];
    return rows.map(function (p) {
        return {
            "eventid": p.eventid,
            "triggerid": p.objectid,
            "trigger": p.name,
            "severity": parseInt(p.severity, 10),
            "since": parseInt(p.clock, 10),
            "acknowledged": bool(p.acknowledged),
            "suppressed": bool(p.suppressed)
        };
    });
}

// Réponse trigger.get (selectHosts) → map triggerid → { name, hostid } du 1er host
// (name/hostid "" sinon). hostid alimente les quick-links vers le frontend Zabbix (v0.5.0).
function parseTriggers(res) {
    var rows = (res && res.result) || [];
    var map = {};
    for (var i = 0; i < rows.length; i++) {
        var t = rows[i];
        var h = (t.hosts && t.hosts.length) ? t.hosts[0] : null;
        map[t.triggerid] = {
            "name": h ? h.name : "",
            "hostid": h ? h.hostid : ""
        };
    }
    return map;
}

// Joint les problèmes partiels avec la map de hosts → modèle de domaine final.
// triggerid absent de la map (trigger désactivé ou supprimé : trigger.get est appelé
// avec monitored:true, cf. query) → le problème est ÉCARTÉ. Avant v0.6.1 il était gardé
// avec host/hostid "" (« best-effort ») ; or un trigger désactivé ne se résout jamais
// côté Zabbix, donc ces problèmes s'accumulaient indéfiniment dans l'affichage (#8).
// triggerid + hostid sont exposés pour les quick-links (deep-links frontend Zabbix).
function joinProblems(problems, hostMap) {
    return problems.filter(function (p) {
        return hostMap[p.triggerid] !== undefined;
    }).map(function (p) {
        var h = hostMap[p.triggerid];
        return {
            "eventid": p.eventid,
            "triggerid": p.triggerid,
            "host": h.name,
            "hostid": h.hostid,
            "trigger": p.trigger,
            "severity": p.severity,
            "since": p.since,
            "acknowledged": p.acknowledged,
            "suppressed": p.suppressed
        };
    });
}

// Sévérité active la plus haute → couleur du badge. -1 si aucun problème (RAS/vert).
function worstSeverity(problems) {
    var w = -1;
    for (var i = 0; i < problems.length; i++)
        if (problems[i].severity > w)
            w = problems[i].severity;
    return w;
}

// Compteur par niveau de sévérité. Les 6 clés (0-5) sont toujours présentes (0 inclus)
// pour un rendu déterministe.
function countsBySeverity(problems) {
    var c = {
        "0": 0,
        "1": 0,
        "2": 0,
        "3": 0,
        "4": 0,
        "5": 0
    };
    for (var i = 0; i < problems.length; i++) {
        var s = problems[i].severity;
        if (c[s] !== undefined)
            c[s] += 1;
    }
    return c;
}

// Delta entre deux états (par eventid) → { added, resolved }. Fonction PURE de
// (état précédent, état courant) : base des notifications (v0.2.0), testée sans notif.
// `added` = présents dans curr mais pas prev ; `resolved` = présents dans prev mais pas
// curr. L'ordre de chaque liste suit sa source.
function diffProblems(prev, curr) {
    var prevIds = {}, currIds = {}, i;
    for (i = 0; i < prev.length; i++)
        prevIds[prev[i].eventid] = true;
    for (i = 0; i < curr.length; i++)
        currIds[curr[i].eventid] = true;
    return {
        "added": curr.filter(function (p) {
            return !prevIds[p.eventid];
        }),
        "resolved": prev.filter(function (p) {
            return !currIds[p.eventid];
        })
    };
}
