#include "tray.h"

#include <KStatusNotifierItem>
#include <LayerShellQt/Window>
#include <QGuiApplication>
#include <QMenu>
#include <QScreen>
#include <QSystemTrayIcon>

Tray::Tray(FleetModel *model, AppSettings *settings, QWindow *panel, ScreenLock *lock, QObject *parent)
    : QObject(parent), m_settings(settings), m_panel(panel)
{
    auto *visibility = new Visibility(panel, lock, this);
    connect(visibility, &Visibility::changed, model, &FleetModel::setPanelIsVisible);
    connect(panel, &QWindow::activeChanged, this, [this] {
        if (!m_panel->isActive())
            m_panel->hide();
    });
    connect(panel, &QWindow::visibleChanged, this, [this](bool isVisible) {
        if (!isVisible)
            m_hiddenFor.start();
    });
    connect(settings, &AppSettings::changed, this, &Tray::apply);
    apply();
}

Tray::~Tray() = default;

QMenu *Tray::makeMenu()
{
    auto *menu = new QMenu;
    menu->addAction(QIcon::fromTheme("window"), "Open Fleety", this, &Tray::openWanted);
    menu->addAction(QIcon::fromTheme("settings-configure"), "Settings…", this, &Tray::settingsWanted);
    menu->addSeparator();
    menu->addAction(QIcon::fromTheme("application-exit"), "Quit Fleety", this, &Tray::quitWanted);
    return menu;
}

bool Tray::keepsRunning() const
{
    return m_settings->showsTray() && QSystemTrayIcon::isSystemTrayAvailable();
}

void Tray::apply()
{
    if (m_settings->showsTray() == bool(m_item))
        return;
    if (m_item) {
        m_panel->hide();
        m_item.reset();
        return;
    }
    m_item = std::make_unique<KStatusNotifierItem>("fleety");
    m_item->setCategory(KStatusNotifierItem::Hardware);
    m_item->setStatus(KStatusNotifierItem::Active);
    m_item->setTitle("Fleety");
    m_item->setToolTipTitle("Fleety");
    m_item->setIconByName("com.sidlakkoju.fleety-symbolic");
    m_item->setStandardActionsEnabled(false);
    m_item->setContextMenu(makeMenu());
    connect(m_item.get(), &KStatusNotifierItem::activateRequested, this, [this](bool, const QPoint &click) { togglePanel(click); });
    connect(m_item.get(), &KStatusNotifierItem::secondaryActivateRequested, this, &Tray::openWanted);
}

void Tray::togglePanel(const QPoint &click)
{
    if (m_panel->isVisible()) {
        m_panel->hide();
        return;
    }
    if (m_hiddenFor.isValid() && m_hiddenFor.elapsed() < 300)
        return;
    place(click);
    m_panel->show();
    m_panel->requestActivate();
}

void Tray::place(const QPoint &click)
{
    QScreen *screen = click.isNull() ? nullptr : QGuiApplication::screenAt(click);
    if (!screen)
        screen = QGuiApplication::primaryScreen();
    const QRect full = screen->geometry();
    const QPoint at = click.isNull() ? full.bottomRight() : click;
    const bool isLeft = at.x() < full.center().x(), isTop = at.y() < full.center().y();
    const int gap = 8, wide = m_panel->width();
    const int fromEdge = std::clamp((isLeft ? at.x() - full.left() : full.right() - at.x()) - wide / 2, gap, std::max(gap, full.width() - wide - gap));
    m_panel->setScreen(screen);

    if (QGuiApplication::platformName() == "wayland") {
        auto *layer = LayerShellQt::Window::get(m_panel);
        layer->setLayer(LayerShellQt::Window::LayerTop);
        layer->setScope("fleety-panel");
        layer->setExclusiveZone(0);
        layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
        layer->setAnchors(LayerShellQt::Window::Anchors(isTop ? LayerShellQt::Window::AnchorTop : LayerShellQt::Window::AnchorBottom)
                          | (isLeft ? LayerShellQt::Window::AnchorLeft : LayerShellQt::Window::AnchorRight));
        layer->setMargins(QMargins(fromEdge, gap, fromEdge, gap));
        return;
    }
    const QRect room = screen->availableGeometry();
    m_panel->setPosition(isLeft ? full.left() + fromEdge : full.right() - fromEdge - wide,
                         isTop ? room.top() + gap : room.bottom() - gap - m_panel->height());
}
