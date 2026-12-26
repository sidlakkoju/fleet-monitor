#pragma once

#include "fleetmodel.h"
#include "visibility.h"

#include <QElapsedTimer>
#include <QPoint>
#include <memory>

class KStatusNotifierItem;
class QMenu;

class Tray : public QObject {
    Q_OBJECT

public:
    Tray(FleetModel *model, AppSettings *settings, QWindow *panel, ScreenLock *lock, QObject *parent = nullptr);
    ~Tray() override;

    bool keepsRunning() const;
    void togglePanel(const QPoint &click);

public slots:
    void showPanel() { togglePanel({}); }

signals:
    void openWanted();
    void settingsWanted();
    void quitWanted();

private:
    QMenu *makeMenu();
    void apply();
    void place(const QPoint &click);

    AppSettings *m_settings;
    QWindow *m_panel;
    std::unique_ptr<KStatusNotifierItem> m_item;
    QElapsedTimer m_hiddenFor;
};
