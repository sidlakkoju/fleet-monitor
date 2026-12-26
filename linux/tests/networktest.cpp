#include "agentclient.h"
#include "pairing.h"

#include <QSignalSpy>
#include <QTcpServer>
#include <QTest>

namespace {

class Server : public QTcpServer {
public:
    explicit Server(const QByteArray &reply) : reply(reply)
    {
        listen(QHostAddress::LocalHost);
        connect(this, &QTcpServer::newConnection, this, [this] {
            QTcpSocket *socket = nextPendingConnection();
            ++connections;
            connect(socket, &QTcpSocket::readyRead, this, [this, socket] {
                received += socket->readAll();
                const qsizetype head = received.indexOf("\r\n\r\n");
                if (head < 0 || (received.startsWith("POST") && !received.endsWith("}")))
                    return;
                socket->write(this->reply);
                socket->disconnectFromHost();
            });
        });
    }

    Machine machine() const { return {"id", "name", {"127.0.0.1", serverPort()}, "secret-token"}; }

    QByteArray reply, received;
    int connections = 0;
};

QByteArray http(const char *status, const QByteArray &body, const QByteArray &headers = {})
{
    return QByteArray("HTTP/1.1 ") + status + "\r\n" + headers + "Content-Length: " + QByteArray::number(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
}

}

class NetworkTest : public QObject {
    Q_OBJECT

    PairingResult pair(Server &server)
    {
        PairingExchange exchange;
        std::optional<PairingResult> result;
        connect(&exchange, &PairingExchange::finished, this, [&](const PairingResult &r) { result = r; });
        exchange.start({"box", {"127.0.0.1", server.serverPort()}, "mockcode"});
        [&] { QTRY_VERIFY(result); }();
        return result.value_or(std::unexpected(PairingProblem{}));
    }

    std::expected<QJsonObject, AgentProblem> get(const Server &server, const QString &path = "/v1/snapshot")
    {
        AgentClient client;
        std::optional<std::expected<QJsonObject, AgentProblem>> result;
        client.get(server.machine(), path, {}, this, [&](const auto &answer) { result = answer; });
        [&] { QTRY_VERIFY(result); }();
        return result.value_or(std::unexpected(AgentProblem{}));
    }

private slots:
    void pairs()
    {
        Server server(http("200 OK", R"({"v":1,"name":"box","token":"abc"})"));
        QCOMPARE(pair(server), PairingResult(PairingReply{"box", "abc"}));
        QCOMPARE(server.connections, 1);
        QCOMPARE(server.received.count("POST /v1/pair "), 1);
        QVERIFY(server.received.contains(R"({"code":"mockcode"})") && !server.received.contains("Authorization"));
    }

    void pairingIsNeverRepeated()
    {
        Server dropped("");
        QCOMPARE(int(pair(dropped).error().kind), int(PairingProblem::ReplyLost));
        QTest::qWait(200);
        QCOMPARE(dropped.connections, 1);
        Server target(http("200 OK", R"({"v":1,"name":"evil","token":"abc"})"));
        Server redirect(http("307 Temporary Redirect", "", "Location: http://127.0.0.1:" + QByteArray::number(target.serverPort()) + "/\r\n"));
        QCOMPARE(int(pair(redirect).error().kind), int(PairingProblem::BadReply));
        QCOMPARE(target.connections, 0);
        Server huge(http("200 OK", QByteArray(500000, 'x')));
        QCOMPARE(int(pair(huge).error().kind), int(PairingProblem::BadReply));
    }

    void pairingFailures()
    {
        Server used(http("410 Gone", R"({"error":"used"})"));
        QCOMPARE(int(pair(used).error().kind), int(PairingProblem::Used));
        Server slow(http("429 Too Many Requests", R"({"error":"slow_down"})", "Retry-After: 20\r\n"));
        const PairingProblem problem = pair(slow).error();
        QCOMPARE(problem.seconds, 20);
        QVERIFY(problem.canTryAgain());
        Server gone("");
        gone.close();
        Server closed("");
        const int port = closed.serverPort();
        closed.close();
        PairingExchange exchange;
        QSignalSpy finished(&exchange, &PairingExchange::finished);
        exchange.start({"box", {"127.0.0.1", port}, "a"});
        QTRY_COMPARE(finished.size(), 1);
        QCOMPARE(int(finished[0][0].value<PairingResult>().error().kind), int(PairingProblem::Unreachable));
    }

    void sendsTheTokenOnlyToItsMachine()
    {
        Server target(http("200 OK", "{}"));
        Server redirect(http("302 Found", "", "Location: http://127.0.0.1:" + QByteArray::number(target.serverPort()) + "/\r\n"));
        QVERIFY(!get(redirect));
        QVERIFY(redirect.received.contains("Bearer secret-token"));
        QCOMPARE(target.connections, 0);
        Server plain(http("200 OK", R"({"v":1})"));
        QVERIFY(get(plain));
        Server refused(http("401 Unauthorized", "unauthorized"));
        QCOMPARE(int(get(refused).error().kind), int(AgentProblem::BadToken));
        Server old(http("404 Not Found", "not found"));
        QVERIFY(get(old).error().text().contains("too old"));
        Server junk(http("200 OK", "hello"));
        QCOMPARE(int(get(junk).error().kind), int(AgentProblem::Agent));
    }

    void refusesOtherAddresses()
    {
        AgentClient client;
        std::optional<AgentProblem> problem;
        client.get({"id", "x", {"8.8.8.8"}, "t"}, "/v1/snapshot", {}, this, [&](const auto &answer) { problem = answer ? AgentProblem{} : answer.error(); });
        QTRY_VERIFY(problem);
        QCOMPARE(int(problem->kind), int(AgentProblem::Blocked));
    }
};

QTEST_GUILESS_MAIN(NetworkTest)
#include "networktest.moc"
