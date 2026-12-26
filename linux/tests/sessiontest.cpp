#include "session.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QTest>

class Echo : public QObject {
    Q_OBJECT

public slots:
    QString echo(const QString &text) { return text; }
};

class SessionTest : public QObject {
    Q_OBJECT

private slots:
    void answersOtherProgramsAfterAdoptingTheDesktop()
    {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (!bus.isConnected())
            QSKIP("There is no session bus");
        Echo echo;
        QVERIFY(bus.registerObject("/echo", &echo, QDBusConnection::ExportAllSlots));
        QDBusConnection other = QDBusConnection::connectToBus(QDBusConnection::SessionBus, "other");
        QDBusMessage ask = QDBusMessage::createMethodCall(bus.baseService(), "/echo", {}, "echo");
        ask << "hello";
        QDBusPendingCallWatcher watcher(other.asyncCall(ask, 5000));
        QTRY_VERIFY_WITH_TIMEOUT(watcher.isFinished(), 6000);
        const QDBusPendingReply<QString> answer = watcher;
        QVERIFY2(!answer.isError(), qPrintable(answer.error().message()));
        QCOMPARE(answer.value(), QString("hello"));
    }
};

int main(int argc, char **argv)
{
    for (const char *name : {"WAYLAND_DISPLAY", "DISPLAY", "QT_QPA_PLATFORM"})
        qunsetenv(name);
    adoptDesktopSession();
    QCoreApplication app(argc, argv);
    SessionTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "sessiontest.moc"
