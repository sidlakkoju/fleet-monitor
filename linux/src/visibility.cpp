#include "visibility.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QEvent>
#include <QTimer>

ScreenLock::ScreenLock(QObject *parent) : QObject(parent)
{
    const QString service = "org.freedesktop.ScreenSaver", path = "/ScreenSaver";
    QDBusConnection bus = QDBusConnection::sessionBus();
    bus.connect(service, path, service, "ActiveChanged", this, SLOT(setLocked(bool)));
    auto *watcher = new QDBusPendingCallWatcher(bus.asyncCall(QDBusMessage::createMethodCall(service, path, service, "GetActive")), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, watcher] {
        const QDBusPendingReply<bool> reply = *watcher;
        if (reply.isValid())
            setLocked(reply.value());
        watcher->deleteLater();
    });
}

void ScreenLock::setLocked(bool isLocked)
{
    if (isLocked == m_isLocked)
        return;
    m_isLocked = isLocked;
    emit changed();
}

Visibility::Visibility(QWindow *window, ScreenLock *lock, QObject *parent) : QObject(parent), m_window(window), m_lock(lock)
{
    window->installEventFilter(this);
    connect(window, &QWindow::visibilityChanged, this, &Visibility::update);
    connect(lock, &ScreenLock::changed, this, &Visibility::update);
    update();
}

bool Visibility::eventFilter(QObject *watched, QEvent *event)
{
    switch (event->type()) {
    case QEvent::Expose:
    case QEvent::Show:
    case QEvent::Hide:
    case QEvent::WindowStateChange: QTimer::singleShot(0, this, &Visibility::update); break;
    default: break;
    }
    return QObject::eventFilter(watched, event);
}

void Visibility::update()
{
    const bool isVisible = m_window && m_window->isVisible() && m_window->isExposed() && !(m_window->windowStates() & Qt::WindowMinimized)
        && !m_lock->isLocked();
    if (isVisible == m_isVisible)
        return;
    m_isVisible = isVisible;
    emit changed(isVisible);
}
