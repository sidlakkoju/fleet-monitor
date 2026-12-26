#include "session.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusVariant>
#include <QStringList>

void adoptDesktopSession()
{
    if (qEnvironmentVariableIsSet("WAYLAND_DISPLAY") || qEnvironmentVariableIsSet("DISPLAY") || qEnvironmentVariableIsSet("QT_QPA_PLATFORM"))
        return;
    int argc = 1;
    char name[] = "fleety";
    char *argv[] = {name, nullptr};
    const QCoreApplication app(argc, argv);
    QDBusMessage ask = QDBusMessage::createMethodCall("org.freedesktop.systemd1", "/org/freedesktop/systemd1", "org.freedesktop.DBus.Properties", "Get");
    ask << "org.freedesktop.systemd1.Manager" << "Environment";
    const QString bus = "fleety-start";
    const QDBusMessage answer = QDBusConnection::connectToBus(QDBusConnection::SessionBus, bus).call(ask, QDBus::Block, 2000);
    QDBusConnection::disconnectFromBus(bus);
    if (answer.type() != QDBusMessage::ReplyMessage)
        return;
    static const QStringList wanted{"WAYLAND_DISPLAY", "DISPLAY", "XAUTHORITY", "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "KDE_FULL_SESSION",
                                    "KDE_SESSION_VERSION", "QT_QPA_PLATFORMTHEME", "XDG_DATA_DIRS", "XDG_CONFIG_DIRS"};
    for (const QString &entry : answer.arguments().value(0).value<QDBusVariant>().variant().toStringList()) {
        const QString key = entry.section(u'=', 0, 0);
        if (wanted.contains(key) && !qEnvironmentVariableIsSet(key.toLatin1()))
            qputenv(key.toLatin1(), entry.section(u'=', 1).toUtf8());
    }
}
