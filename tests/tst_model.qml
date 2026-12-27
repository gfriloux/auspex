import QtQuick
import QtTest
import "../src/model/problems.js" as Model
import "../src/model/format.js" as Format

TestCase {
    name: "model"

    function test_severityLabel() {
        compare(Format.severityLabel(0), "Not classified");
        compare(Format.severityLabel(4), "High");
        compare(Format.severityLabel(5), "Disaster");
        compare(Format.severityLabel(9), "Unknown");
    }

    function test_connectionLabel() {
        compare(Format.connectionLabel("live"), "LIVE");
        compare(Format.connectionLabel("polling"), "interrogation…");
        compare(Format.connectionLabel("unauthorized"), "non autorisé");
        compare(Format.connectionLabel("zzz"), "—"); // statut inconnu
    }

    function test_connectionColor() {
        compare(Format.connectionColor("live"), "#a6e3a1");
        compare(Format.connectionColor("error"), "#f38ba8");
        compare(Format.connectionColor("idle"), "#6c7086");
        compare(Format.connectionColor("zzz"), "#6c7086"); // repli
    }

    function test_notificationContent_single() {
        var now = 1700000000000; // ms
        var c = Format.notificationContent([{
                "host": "web01",
                "trigger": "CPU élevé",
                "severity": 4,
                "since": 1699999999 // ~1 s → « à l'instant »
            }], now);
        compare(c.title, "web01 · CPU élevé");
        compare(c.body, "High · à l'instant");
    }

    function test_notificationContent_grouped() {
        var c = Format.notificationContent([{
                "severity": 5
            }, {
                "severity": 4
            }, {
                "severity": 4
            }], 1700000000000);
        compare(c.title, "3 nouveaux problèmes");
        compare(c.body, "1 Disaster · 2 High"); // décroissant, non nuls
    }

    function test_notificationUrgency() {
        compare(Format.notificationUrgency([{
            "severity": 2
        }]), "normal");
        compare(Format.notificationUrgency([{
            "severity": 2
        }, {
            "severity": 4
        }]), "critical"); // High présent
        compare(Format.notificationUrgency([]), "normal");
    }

    function test_networkErrorMessage() {
        // Le watchdog et un code HTTP nomment leur cause ; l'URL n'y change rien.
        compare(Format.networkErrorMessage("timeout", "https://z.example.com/api_jsonrpc.php"), "Zabbix injoignable (délai dépassé)");
        compare(Format.networkErrorMessage("http", "http://z.example.com/api_jsonrpc.php", 502), "Réponse HTTP 502");
        // status 0 : la cause est indiscernable, seul le schéma d'URL restreint l'hypothèse.
        verify(Format.networkErrorMessage("unreachable", "https://z.example.com/api_jsonrpc.php").indexOf("certificat TLS") !== -1);
        compare(Format.networkErrorMessage("unreachable", "http://127.0.0.1:8384/api_jsonrpc.php"), "Zabbix injoignable (connexion refusée)");
        // Pas de TLS sans https : ni sur une URL vide, ni sur un hôte qui commence par « https ».
        compare(Format.networkErrorMessage("unreachable", ""), "Zabbix injoignable (connexion refusée)");
        compare(Format.networkErrorMessage("unreachable", "http://httpsecure.example.com/api_jsonrpc.php"), "Zabbix injoignable (connexion refusée)");
    }

    function test_frontendBase() {
        compare(Format.frontendBase("https://z.example.com/api_jsonrpc.php"), "https://z.example.com");
        compare(Format.frontendBase("https://z.example.com/api_jsonrpc.php/"), "https://z.example.com");
        compare(Format.frontendBase("https://z.example.com/"), "https://z.example.com");
        compare(Format.frontendBase(""), "");
    }

    function test_buildFrontendUrl() {
        var tplProblem = "{base}/tr_events.php?triggerid={triggerid}&eventid={eventid}";
        compare(Format.buildFrontendUrl(tplProblem, {
            "base": "https://z",
            "triggerid": "103",
            "eventid": "30"
        }), "https://z/tr_events.php?triggerid=103&eventid=30");
        // hostid vide (orphelin) → URL vide (icône masquée).
        compare(Format.buildFrontendUrl("{base}/zabbix.php?action=problem.view&hostids[]={hostid}", {
            "base": "https://z",
            "hostid": ""
        }), "");
        compare(Format.buildFrontendUrl("", {
            "base": "https://z"
        }), ""); // template vide = désactivé
    }

    function test_relativeTime() {
        var now = 1700000000000; // ms
        compare(Format.relativeTime(0, now), "");
        compare(Format.relativeTime(1699999970, now), "à l'instant");
        compare(Format.relativeTime(1699999700, now), "il y a 5 min");
        compare(Format.relativeTime(1699989200, now), "il y a 3 h");
        compare(Format.relativeTime(1699827200, now), "il y a 2 j");
    }

    // Zabbix renvoie des chaînes : la normalisation int/bool doit avoir lieu.
    function test_parseProblems_normalizes() {
        var res = {
            "result": [{
                    "eventid": "9",
                    "objectid": "5",
                    "name": "X",
                    "severity": "3",
                    "clock": "1700000000",
                    "acknowledged": "1",
                    "suppressed": "0"
                }]
        };
        var p = Model.parseProblems(res);
        compare(p.length, 1);
        compare(p[0].severity, 3); // int
        compare(p[0].since, 1700000000); // int
        compare(p[0].triggerid, "5"); // id conservé en chaîne
        compare(p[0].acknowledged, true);
        compare(p[0].suppressed, false);
    }

    function test_parseTriggers_firstHostOrEmpty() {
        var res = {
            "result": [{
                    "triggerid": "5",
                    "hosts": [{
                            "hostid": "1",
                            "name": "web01"
                        }]
                }, {
                    "triggerid": "6",
                    "hosts": []
                }]
        };
        var m = Model.parseTriggers(res);
        compare(m["5"].name, "web01");
        compare(m["5"].hostid, "1");
        compare(m["6"].name, ""); // hosts vide → name/hostid ""
        compare(m["6"].hostid, "");
    }

    // Un triggerid inconnu de la map (trigger désactivé/supprimé, cf. #8) est écarté,
    // plutôt que gardé avec un host vide (ancien comportement « best-effort »).
    function test_joinProblems_dropsMissingHost() {
        var joined = Model.joinProblems([{
                    "eventid": "1",
                    "triggerid": "404",
                    "trigger": "T",
                    "severity": 2,
                    "since": 1,
                    "acknowledged": false,
                    "suppressed": false
                }], {});
        compare(joined.length, 0);
    }

    // Un triggerid connu de la map est joint normalement (pas de régression).
    function test_joinProblems_keepsKnownHost() {
        var joined = Model.joinProblems([{
                    "eventid": "1",
                    "triggerid": "5",
                    "trigger": "T",
                    "severity": 2,
                    "since": 1,
                    "acknowledged": false,
                    "suppressed": false
                }], {
            "5": {
                "name": "web01",
                "hostid": "1"
            }
        });
        compare(joined.length, 1);
        compare(joined[0].host, "web01");
        compare(joined[0].hostid, "1");
        compare(joined[0].triggerid, "5");
    }

    function test_worstSeverity() {
        compare(Model.worstSeverity([]), -1); // RAS
        compare(Model.worstSeverity([{
                    "severity": 2
                }, {
                    "severity": 5
                }, {
                    "severity": 3
                }]), 5);
    }

    function test_countsBySeverity() {
        var c = Model.countsBySeverity([{
                    "severity": 5
                }, {
                    "severity": 5
                }, {
                    "severity": 2
                }]);
        compare(c["5"], 2);
        compare(c["2"], 1);
        compare(c["0"], 0); // les 6 niveaux toujours présents
        compare(c["4"], 0);
    }

    function test_diffProblems_noChange() {
        var a = [{
                "eventid": "1"
            }, {
                "eventid": "2"
            }];
        var d = Model.diffProblems(a, a);
        compare(d.added.length, 0);
        compare(d.resolved.length, 0);
    }

    function test_severityColor() {
        compare(Format.severityColor(5), "#f38ba8"); // Disaster
        compare(Format.severityColor(0), "#6c7086"); // Not classified
        compare(Format.severityColor(2), "#f9e2af"); // Warning
        compare(Format.severityColor(-1), "#a6e3a1"); // RAS → vert
        compare(Format.severityColor(9), "#a6e3a1"); // hors plage → vert
    }

    // `result` doit être un tableau (vide accepté) ; tout le reste = réponse invalide (#17).
    function test_hasResultArray() {
        compare(Model.hasResultArray({
            "result": []
        }), true);
        compare(Model.hasResultArray({
            "result": [{
                    "triggerid": "5"
                }]
        }), true);
        compare(Model.hasResultArray({}), false);
        compare(Model.hasResultArray({
            "result": null
        }), false);
        compare(Model.hasResultArray({
            "result": {}
        }), false);
        compare(Model.hasResultArray({
            "result": ""
        }), false);
        compare(Model.hasResultArray(null), false);
        compare(Model.hasResultArray(undefined), false);
    }

    function test_rpcError() {
        compare(Model.rpcError({
            "result": []
        }), null);
        var g = Model.rpcError({
            "error": {
                "code": -32602,
                "message": "Invalid params.",
                "data": "Cannot read severities."
            }
        });
        verify(g.message.indexOf("Invalid params.") !== -1);
        compare(g.unauthorized, false);
        var a = Model.rpcError({
            "error": {
                "code": -32602,
                "message": "Not authorised.",
                "data": "Session terminated, re-login, please."
            }
        });
        compare(a.unauthorized, true);
    }
}
