#include "setup.h"

#include <QFile>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>

class SetupTest : public QObject {
    Q_OBJECT

    std::unique_ptr<QTemporaryDir> folder;
    std::unique_ptr<AppSettings> settings;
    std::unique_ptr<Setup> setup;

    void write(const QString &name, const QByteArray &text)
    {
        QFile file(folder->filePath(name));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(text);
    }

    QByteArray status(const QByteArray &monitoring, const QByteArray &more = {})
    {
        return "{\"v\":1,\"version\":\"0.2.0\",\"tailscale\":\"connected\",\"access\":\"needed\",\"monitoring\":{\"supported\":true," + monitoring + "}," + more
            + "\"ai\":{\"on\":" + (more.contains("AI") ? "true" : "false") + ",\"tools\":[\"Claude\"]}}";
    }

    void make(const QByteArray &before, const QByteArray &after)
    {
        write("status", before);
        write("after", after);
        write("agent", "#!/bin/sh\ncd \"$(dirname \"$0\")\"\necho \"$2\" >>calls\ncase $2 in status) ;; *) cp after status ;; esac\ncat status\n");
        QFile::setPermissions(folder->filePath("agent"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        setup = std::make_unique<Setup>(folder->filePath("agent"), settings.get());
    }

    QStringList calls()
    {
        QFile file(folder->filePath("calls"));
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()).split(u'\n', Qt::SkipEmptyParts) : QStringList();
    }

private slots:
    void initTestCase()
    {
        QStandardPaths::setTestModeEnabled(true);
        QCoreApplication::setOrganizationName("fleety-test");
        QCoreApplication::setApplicationName("setuptest");
        qunsetenv("APPIMAGE");
    }
    void init()
    {
        QSettings().clear();
        folder = std::make_unique<QTemporaryDir>();
        settings = std::make_unique<AppSettings>();
    }
    void cleanup()
    {
        setup.reset();
        QSettings().clear();
    }

    void opensOnceByItself()
    {
        make(status("\"on\":false"), "{}");
        QSignalSpy wanted(setup.get(), &Setup::wanted);
        setup->start();
        QTRY_VERIFY(setup->isReady());
        QTRY_COMPARE(wanted.count(), 1);

        make(status("\"on\":false"), "{}");
        QSignalSpy again(setup.get(), &Setup::wanted);
        setup->start();
        QTRY_VERIFY(setup->isReady());
        QTest::qWait(50);
        QCOMPARE(again.count(), 0);
    }

    void staysAwayFromAnAgentThatRuns()
    {
        make(status("\"on\":true,\"answers\":true,\"byApp\":false,\"version\":\"abc1234\""), "{}");
        QSignalSpy wanted(setup.get(), &Setup::wanted);
        setup->start();
        QTRY_VERIFY(setup->isReady());
        QTest::qWait(50);
        QCOMPARE(wanted.count(), 0);
        QCOMPARE(calls(), QStringList{"status"});
        QVERIFY(setup->canPair());
    }

    void upgradesItsOwnAgent_data()
    {
        QTest::addColumn<QByteArray>("version");
        QTest::addColumn<bool>("upgrades");
        QTest::newRow("older") << QByteArray("0.1.9") << true;
        QTest::newRow("same") << QByteArray("0.2.0") << false;
        QTest::newRow("newer") << QByteArray("0.10.0") << false;
        QTest::newRow("a build from a clone") << QByteArray("dev") << false;
    }
    void upgradesItsOwnAgent()
    {
        QFETCH(QByteArray, version);
        QFETCH(bool, upgrades);
        const QByteArray now = status(QByteArray("\"on\":true,\"byApp\":true,\"version\":\"@\"").replace('@', version));
        make(now, now);
        setup->start();
        QTRY_VERIFY(setup->isReady());
        QTest::qWait(150);
        QCOMPARE(calls().contains("monitoring-on"), upgrades);
    }

    void aiTurnsMonitoringOnFirst()
    {
        make(status("\"on\":false"), status("\"on\":true,\"answers\":true,\"byApp\":true,\"version\":\"0.2.0\"", "\"x\":\"AI\","));
        setup->start();
        QTRY_VERIFY(setup->isReady());
        QVERIFY(setup->steps().isEmpty());
        setup->setReadsAI(true);
        QCOMPARE(setup->busy(), "ai");
        QTRY_COMPARE(setup->busy(), QString());
        QCOMPARE(calls(), (QStringList{"status", "monitoring-on", "ai-on"}));
        QVERIFY(setup->readsAI());
        QCOMPARE(setup->steps().size(), 1);
        QCOMPARE(setup->steps()[0].toMap()["id"], "access");
    }

    void failureStopsTheRestAndIsShown()
    {
        make(status("\"on\":false"), status("\"on\":false", "\"error\":\"systemd could not start the agent\","));
        setup->start();
        QTRY_VERIFY(setup->isReady());
        setup->setReadsAI(true);
        QTRY_COMPARE(setup->busy(), QString());
        QCOMPARE(calls(), (QStringList{"status", "monitoring-on"}));
        QCOMPARE(setup->problem(), "systemd could not start the agent");
        QVERIFY(!setup->monitors());
    }

    void decliningThePasswordIsNotAnError()
    {
        const QByteArray on = "\"on\":true,\"answers\":true,\"byApp\":true,\"version\":\"0.2.0\"";
        make(status(on), status(on, "\"error\":\"cancelled\","));
        setup->start();
        QTRY_COMPARE(setup->steps().size(), 1);
        setup->take("access");
        QTRY_COMPARE(setup->busy(), QString());
        QCOMPARE(setup->problem(), QString());
        QCOMPARE(setup->steps().size(), 1);
    }

    void showsTheCode()
    {
        const QByteArray on = "\"on\":true,\"answers\":true,\"byApp\":true,\"version\":\"0.2.0\"";
        make(status(on), status(on, "\"pairing\":{\"link\":\"fleety://pair\",\"qr\":[\"10\",\"01\"],\"secs\":600},"));
        setup->start();
        QTRY_VERIFY(setup->canPair());
        setup->showCode();
        QTRY_COMPARE(setup->pairingCode(), (QStringList{"10", "01"}));
        setup->setIsWatching(true);
        setup->setIsWatching(false);
        QVERIFY(setup->pairingCode().isEmpty());
    }

    void aMissingAgentIsExplained()
    {
        setup = std::make_unique<Setup>(folder->filePath("absent"), settings.get());
        setup->setReadsAI(true);
        QTRY_COMPARE(setup->busy(), QString());
        QVERIFY(setup->problem().contains("Install Fleety again"));
    }
};

QTEST_MAIN(SetupTest)
#include "setuptest.moc"
