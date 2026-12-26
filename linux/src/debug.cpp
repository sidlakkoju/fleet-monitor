#include "debug.h"

#ifdef FLEETY_DEBUG

#include <QGuiApplication>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QQmlApplicationEngine>
#include <QQuickWindow>

Vault *Debug::vault(QObject *parent)
{
    if (!qEnvironmentVariableIsSet("FLEET_DEBUG_MACHINES"))
        return nullptr;
    QList<Machine> machines;
    for (const QJsonValue &item : QJsonDocument::fromJson(qgetenv("FLEET_DEBUG_MACHINES")).array()) {
        const auto address = MachineAddress::make(item["host"].toString(), item["port"].toInt(MachineAddress::defaultPort));
        if (address)
            machines.append({Machine::newID(), item["name"].toString(), *address, item["token"].toString()});
    }
    return new MemoryVault(machines, parent);
}

void Debug::apply(FleetModel *model, QQmlApplicationEngine *engine)
{
    const QString route = qEnvironmentVariable("FLEET_DEBUG_ROUTE"), kind = route.section(u':', 0, 0), target = route.section(u':', 1);
    QObject *root = engine->rootObjects().value(0);
    const QStringList size = qEnvironmentVariable("FLEET_DEBUG_SIZE").split(u'x');
    if (size.size() == 2)
        qobject_cast<QQuickWindow *>(root)->resize(size[0].toInt(), size[1].toInt());
    QTimer::singleShot(300, model, [=] {
        QString id;
        for (MachineState *state : model->devices()) {
            if (state->name() == target)
                id = state->id();
        }
        if (kind == "detail")
            model->go(id);
        else if (kind == "energy")
            model->openEnergy(id.isEmpty() ? "all" : id);
        else if (kind == "ai")
            model->go("ai");
        else if (kind == "add" || kind == "setup" || kind == "paste" || kind == "edit")
            model->showSheet(kind, id);
        else if (kind == "link")
            model->openLink(target);
        else if (kind == "settings" || kind == "panel")
            QMetaObject::invokeMethod(root, kind == "panel" ? "showPanel" : "showSettings");
    });
    if (const double at = qEnvironmentVariable("FLEET_DEBUG_SCROLL").toDouble(); at > 0)
        QTimer::singleShot(2500, model, [=] { QMetaObject::invokeMethod(root, "scrollTo", QVariant(at)); });
    if (const QString shot = qEnvironmentVariable("FLEET_DEBUG_SHOT"); !shot.isEmpty()) {
        QTimer::singleShot(int(qEnvironmentVariable("FLEET_DEBUG_SHOT_AFTER", "6").toDouble() * 1000), model, [=] {
            int index = 0;
            for (QWindow *window : QGuiApplication::allWindows()) {
                auto *view = qobject_cast<QQuickWindow *>(window);
                if (view && view->isVisible())
                    view->grabWindow().save(index++ == 0 ? shot + ".png" : shot + QStringLiteral("-%1.png").arg(index));
            }
            QCoreApplication::exit(0);
        });
    }
}

#endif
