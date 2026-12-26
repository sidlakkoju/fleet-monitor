#include "fleetmodel.h"
#include "localagent.h"

#include <QJsonArray>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTest>

namespace {

const QString good = "fleety://pair?host=100.101.102.103&port=9977&code=abcdefgh23456789&name=desktop";

class FakeSource : public Source {
public:
    void get(const Machine &machine, const QString &path, const QUrlQuery &, QObject *, const JsonReply &reply) override
    {
        asked.append(machine.id + path);
        if (answers.contains(path))
            reply(answers[path]);
        else
            reply(std::unexpected(AgentProblem{AgentProblem::Refused, {}}));
    }
    LiveStream *stream(const Machine &machine, int, QObject *parent) override
    {
        streams.append(machine.id);
        return new LiveStream(parent);
    }

    QHash<QString, QJsonObject> answers;
    QStringList asked, streams;
};

class FakeExchange : public PairingExchange {
public:
    void start(const PairingLink &link) override
    {
        ++tries;
        last = link;
        emit finished(result);
    }

    static inline int tries = 0;
    static inline PairingLink last;
    static inline PairingResult result = PairingReply{"desktop", "new-token"};
};

Machine machine(const QString &id, const QString &host) { return {id, id, {host}, "token"}; }

}

class ModelTest : public QObject {
    Q_OBJECT

    std::unique_ptr<AppSettings> settings;
    std::unique_ptr<MemoryVault> vault;
    std::unique_ptr<FakeSource> remote, local;
    std::unique_ptr<FleetModel> model;

    void make(const QList<Machine> &machines)
    {
        model.reset();
        vault = std::make_unique<MemoryVault>(machines);
        remote = std::make_unique<FakeSource>();
        local = std::make_unique<FakeSource>();
        const Machine here{Machine::localID, "here", {"localhost"}, {}};
        model = std::make_unique<FleetModel>(vault.get(), settings.get(), remote.get(), local.get(), here, QStringList{"here", "100.100.1.1"});
        model->setExchange([] { return new FakeExchange; });
        model->load();
    }

private slots:
    void initTestCase()
    {
        QStandardPaths::setTestModeEnabled(true);
        QCoreApplication::setOrganizationName("fleety-test");
        QCoreApplication::setApplicationName("modeltest");
        QSettings().clear();
        settings = std::make_unique<AppSettings>();
    }
    void init()
    {
        FakeExchange::tries = 0;
        FakeExchange::result = PairingReply{"desktop", "new-token"};
    }
    void cleanupTestCase()
    {
        model.reset();
        QSettings().clear();
    }

    void showsThisComputerWithNothingPaired()
    {
        make({});
        QCOMPARE(model->devices().size(), 1);
        QCOMPARE(model->devices()[0]->id(), Machine::localID);
        QVERIFY(!model->nothingAnswers());
    }

    void neverShowsThisComputerTwice_data()
    {
        QTest::addColumn<QString>("host");
        for (const char *host : {"here", "here.tail1.ts.net", "100.100.1.1"})
            QTest::newRow(host) << host;
    }
    void neverShowsThisComputerTwice()
    {
        QFETCH(QString, host);
        make({machine("paired", host), machine("other", "other")});
        QCOMPARE(model->devices().size(), 2);
        QCOMPARE(model->devices()[0]->id(), "paired");
        model->setWindowIsVisible(true);
        QTRY_VERIFY(local->asked.contains("paired/v1/snapshot"));
        QVERIFY(!remote->asked.contains("paired/v1/snapshot"));
        QVERIFY(remote->asked.contains("other/v1/snapshot"));
        model->remove("paired");
        QCOMPARE(model->devices()[0]->id(), Machine::localID);
    }

    void samplesOnlyWhileVisible()
    {
        make({machine("a", "a")});
        QCOMPARE(model->running(), ActivityPlan());
        QTest::qWait(50);
        QVERIFY(remote->asked.isEmpty() && local->asked.isEmpty());
        model->setWindowIsVisible(true);
        QCOMPARE(model->running(), (ActivityPlan{true, {}}));
        model->go("a");
        QCOMPARE(model->running(), (ActivityPlan{true, "a"}));
        QCOMPARE(remote->streams, QStringList{"a"});
        model->setShowsEnergy(true);
        QCOMPARE(model->running(), (ActivityPlan{true, {}}));
        model->setWindowIsVisible(false);
        QCOMPARE(model->running(), ActivityPlan());
        model->setPanelIsVisible(true);
        QCOMPARE(model->running(), (ActivityPlan{true, {}}));
        model->setPanelIsVisible(false);
        QCOMPARE(model->running(), ActivityPlan());
    }

    void switchKeepsTheDevice()
    {
        make({machine("a", "a")});
        model->go("a");
        QCOMPARE(model->page(), "detail");
        model->setShowsEnergy(true);
        QCOMPARE(model->page(), "energy");
        QCOMPARE(model->place(), "a");
        model->go("all");
        QCOMPARE(model->page(), "energy");
        model->setShowsEnergy(false);
        QCOMPARE(model->page(), "overview");
        model->go("ai");
        QVERIFY(!model->canShowEnergy());
        model->go("gone");
        QCOMPARE(model->place(), "all");
    }

    void loadsOnlyWhatIsOnScreen()
    {
        make({machine("a", "a")});
        model->setWindowIsVisible(true);
        QVERIFY(remote->asked.contains("a/v1/ai"));
        QVERIFY(!remote->asked.contains("a/v1/tokens") && !remote->asked.contains("a/v1/history"));
        model->go("a");
        QVERIFY(remote->asked.contains("a/v1/history"));
        model->go("ai");
        QVERIFY(remote->asked.contains("a/v1/tokens") && local->asked.contains(Machine::localID + "/v1/tokens"));
    }

    void tokensJoinTheirProvider()
    {
        make({});
        const double t = double(QDateTime::currentSecsSinceEpoch()) - 3600;
        const QJsonObject count{{"input", 10}, {"cacheRead", 0}, {"cacheWrite", 0}, {"output", 0}};
        QJsonObject bar = count;
        bar["t"] = t;
        bar["end"] = t + 3600;
        const auto provider = [&](const char *id, const char *name) {
            return QJsonObject{{"id", id}, {"name", name}, {"total", count}, {"models", QJsonArray()}, {"bars", QJsonArray{bar}}};
        };
        local->answers["/v1/tokens"] = {{"v", 1}, {"start", t}, {"end", t + 3600}, {"providers", QJsonArray{provider("grok", "Grok Build"), provider("claude", "Claude")}}};
        local->answers["/v1/ai"] = {{"v", 1}, {"start", t}, {"end", t + 3600}, {"step", 600},
                                    {"accounts", QJsonArray{QJsonObject{{"id", "x"}, {"provider", "claude"}, {"name", "Claude"}, {"readAt", t}, {"windows", QJsonArray()}}}}};
        model->setWindowIsVisible(true);
        model->go("ai");
        const QVariantMap page = model->aiPage();
        const QVariantList panels = page["panels"].toList();
        QCOMPARE(page["state"].toString(), "ready");
        QCOMPARE(panels.size(), 2);
        QCOMPARE(panels[0].toMap()["tokens"].toMap()["id"].toString(), "claude");
        QCOMPARE(panels[0].toMap()["accounts"].toList().size(), 1);
        QCOMPARE(panels[1].toMap()["name"].toString(), "grok build");
    }

    void pairing()
    {
        make({});
        QSignalSpy attention(model.get(), &FleetModel::attentionWanted);
        model->openLink(good);
        QCOMPARE(attention.size(), 1);
        QCOMPARE(model->sheet(), "pair");
        QCOMPARE(FakeExchange::tries, 0);
        QVERIFY(vault->machines.isEmpty());
        model->pairing()->start();
        QCOMPARE(FakeExchange::tries, 1);
        QCOMPARE(FakeExchange::last.code, "abcdefgh23456789");
        QCOMPARE(vault->machines.size(), 1);
        QCOMPARE(vault->machines[0].token, "new-token");
        QCOMPARE(model->sheet(), "");
        QCOMPARE(model->devices().size(), 2);
    }

    void pairingAgainKeepsTheName()
    {
        make({{"id", "My PC", {"100.101.102.103"}, "old"}});
        model->openLink(good);
        QCOMPARE(model->sheetInfo()["existing"].toString(), "My PC");
        model->pairing()->start();
        QCOMPARE(vault->machines.size(), 1);
        QCOMPARE(vault->machines[0].name, "My PC");
        QCOMPARE(vault->machines[0].id, "id");
        QCOMPARE(vault->machines[0].token, "new-token");
    }

    void failedPairing()
    {
        make({});
        FakeExchange::result = std::unexpected(PairingProblem{PairingProblem::Expired});
        model->openLink(good);
        model->pairing()->start();
        QCOMPARE(model->pairing()->phase(), "failed");
        QVERIFY(model->pairing()->needsNewCode() && vault->machines.isEmpty());
        model->pairing()->start();
        QCOMPARE(FakeExchange::tries, 1);
        FakeExchange::result = PairingReply{"desktop", "new-token"};
        vault->fails = true;
        model->openLink(good);
        model->pairing()->start();
        QCOMPARE(int(model->pairing()->problem().kind), int(PairingProblem::NotSaved));
        QCOMPARE(model->devices().size(), 1);
    }

    void badLinks()
    {
        make({});
        model->openLink("fleety://pair?host=evil.com&code=a");
        QCOMPARE(model->sheet(), "badLink");
        QVERIFY(!model->readLink("hello").isEmpty());
        model->openLink("fleetmonitor://add?name=a&host=box&token=t");
        QCOMPARE(model->sheet(), "link");
        QVERIFY(!model->sheetInfo().values().contains("t"));
        model->acceptLink();
        QCOMPARE(vault->machines[0].token, "t");
    }

    void formAndOrder()
    {
        make({machine("a", "a"), machine("b", "b")});
        QSignalSpy saved(model.get(), &FleetModel::formSaved);
        model->saveForm("a", " New name ", "a:81", "tok");
        QCOMPARE(saved.takeFirst()[0].toBool(), true);
        QCOMPARE(vault->machines[0].name, "New name");
        QCOMPARE(vault->machines[0].address.port, 81);
        model->saveForm("a", "x", "8.8.8.8", "tok");
        QCOMPARE(saved.takeFirst()[0].toBool(), false);
        model->move("a", 1);
        QCOMPARE(vault->machines[1].id, "a");
        model->move("a", 1);
        QCOMPARE(vault->machines[1].id, "a");
    }

    void missingHelperIsExplained()
    {
        LocalAgent agent("/nowhere/fleety-local");
        QString text;
        agent.get({}, "/v1/snapshot", {}, this, [&](const auto &answer) { text = answer ? "answered" : answer.error().text(); });
        QTRY_VERIFY(text.contains("Install Fleety again"));
    }
};

QTEST_MAIN(ModelTest)
#include "modeltest.moc"
