import QtQuick
import QtTest
import "../src/view"

// Service Zabbix.qml, sans réseau : les handlers de réponse (`_onProblems`, `_onTriggers`)
// sont appelés directement avec un corps JSON-RPC figé. `url`/`token` restent vides, donc
// le service n'est pas `configured` : aucun timer ne tourne, aucune requête ne part.
TestCase {
    id: tc
    name: "service"

    property var svc: null

    Component {
        id: factory
        Zabbix {}
    }

    readonly property var partial: [
        {
            "eventid": "41",
            "triggerid": "203",
            "trigger": "High load on web02",
            "severity": 4,
            "since": 1700000400,
            "acknowledged": false,
            "suppressed": false
        }
    ]
    readonly property string triggersOk: JSON.stringify({
        "jsonrpc": "2.0",
        "result": [
            {
                "triggerid": "203",
                "hosts": [
                    {
                        "hostid": "10203",
                        "name": "web02"
                    }
                ]
            }
        ],
        "id": 1
    })

    // Chaque test part d'un service qui a déjà réussi un poll : 1 problème High, `live`.
    function init() {
        svc = factory.createObject(tc);
        svc._partial = partial;
        svc._onTriggers(triggersOk);
        compare(svc.connectionStatus, "live");
        compare(svc.problems.length, 1);
        compare(svc.worstSeverity, 4);
    }

    function cleanup() {
        svc.destroy();
        svc = null;
    }

    // Le dernier état connu est intact et le statut dit l'échec (DESIGN inv. 7).
    function verifyKeptAsError() {
        compare(svc.connectionStatus, "error");
        verify(svc.errorMessage.length > 0);
        compare(svc.problems.length, 1);
        compare(svc.problems[0].eventid, "41");
        compare(svc.worstSeverity, 4);
        compare(svc.counts["4"], 1);
    }

    // HTTP 200, pas d'`error`, mais `result` absent ou pas un tableau (#17).
    function malformedBodies() {
        return [
            {
                "tag": "result absent",
                "body": "{\"jsonrpc\":\"2.0\",\"id\":1}"
            },
            {
                "tag": "result null",
                "body": "{\"jsonrpc\":\"2.0\",\"result\":null,\"id\":1}"
            },
            {
                "tag": "result objet",
                "body": "{\"jsonrpc\":\"2.0\",\"result\":{},\"id\":1}"
            },
            {
                "tag": "result chaîne",
                "body": "{\"jsonrpc\":\"2.0\",\"result\":\"\",\"id\":1}"
            },
            {
                "tag": "result booléen",
                "body": "{\"jsonrpc\":\"2.0\",\"result\":false,\"id\":1}"
            },
            {
                "tag": "corps null",
                "body": "null"
            }
        ];
    }

    function test_triggerGet_malformedResult_data() {
        return malformedBodies();
    }

    // Sans le contrôle de `result` : map de triggers vide → tous les problèmes écartés →
    // badge vert en `live` alors que des problèmes existent.
    function test_triggerGet_malformedResult(data) {
        svc._partial = partial;
        svc._onTriggers(data.body);
        verifyKeptAsError();
        compare(svc.errorMessage, "Réponse Zabbix invalide (result absent)");
        compare(svc._busy, false);
    }

    function test_problemGet_malformedResult_data() {
        return malformedBodies();
    }

    // Même défaut sur le 1er appel : pas de `result` → liste vide → « RAS » (et un `result`
    // objet levait dans parseProblems, laissant le service bloqué en `_busy`).
    function test_problemGet_malformedResult(data) {
        svc._onProblems(data.body);
        verifyKeptAsError();
        compare(svc._busy, false);
    }

    // Un tableau VIDE est une réponse valide de trigger.get(monitored) : tous les triggers
    // des problèmes renvoyés sont désactivés/supprimés (#8). L'API fait foi (DESIGN inv. 1) :
    // la liste se vide, en `live`.
    function test_triggerGet_emptyArray_isValid() {
        svc._partial = partial;
        svc._onTriggers("{\"jsonrpc\":\"2.0\",\"result\":[],\"id\":1}");
        compare(svc.connectionStatus, "live");
        compare(svc.errorMessage, "");
        compare(svc.problems.length, 0);
        compare(svc.worstSeverity, -1);
    }

    // problem.get avec un tableau vide = aucun problème : `live`, sans 2e appel.
    function test_problemGet_emptyArray_isValid() {
        svc._onProblems("{\"jsonrpc\":\"2.0\",\"result\":[],\"id\":1}");
        compare(svc.connectionStatus, "live");
        compare(svc.problems.length, 0);
        compare(svc.worstSeverity, -1);
    }

    // Un corps qui n'est pas du JSON reste un échec signalé, service relâché.
    function test_unreadableBody_isFailedPoll() {
        svc._partial = partial;
        svc._onTriggers("<html>502</html>");
        verifyKeptAsError();
        compare(svc.errorMessage, "Réponse Zabbix illisible");
        compare(svc._busy, false);
    }

    // Une erreur JSON-RPC reste prioritaire sur le contrôle de `result`.
    function test_triggerGet_rpcError_stillReported() {
        svc._partial = partial;
        svc._onTriggers("{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32602,\"message\":\"Not authorised.\",\"data\":\"Session terminated, re-login, please.\"},\"id\":1}");
        compare(svc.connectionStatus, "unauthorized");
        compare(svc.problems.length, 1);
    }
}
