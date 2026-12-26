#include "agentclient.h"
#include "debug.h"
#include "fleetmodel.h"
#include "items.h"
#include "localagent.h"
#include "palette.h"
#include "session.h"
#include "setup.h"
#include "tray.h"
#include "units.h"
#include "version.h"
#include "visibility.h"

#include <KColorSchemeManager>
#include <KDBusService>
#include <KWindowSystem>
#include <QAbstractItemModel>
#include <QApplication>
#include <QCommandLineParser>
#include <QFile>
#include <QFileInfo>
#include <QIcon>
#include <QPointer>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QStandardPaths>
#include <cstring>

namespace {

QString linkIn(const QStringList &arguments)
{
    for (const QString &argument : arguments.mid(1)) {
        if (looksLikeSetupLink(argument))
            return argument;
    }
    return {};
}

QString bundledShare()
{
    const QString share = QFileInfo(QFileInfo("/proc/self/exe").canonicalPath() + "/../share").canonicalFilePath();
    return QFileInfo::exists(share + "/icons/breeze-dark/index.theme") && QFileInfo::exists(share + "/color-schemes") && !share.startsWith("/usr/")
        ? share : QString();
}

void raise(QWindow *window)
{
    window->show();
    KWindowSystem::updateStartupId(window);
    window->raise();
    KWindowSystem::activateWindow(window);
}

}

int main(int argc, char **argv)
{
    adoptDesktopSession();
    if (!qEnvironmentVariableIsSet("QT_QUICK_CONTROLS_STYLE"))
        QQuickStyle::setStyle("org.kde.desktop");
    const QString share = bundledShare();
    if (!share.isEmpty()) {
        const QByteArray usual = qEnvironmentVariableIsEmpty("XDG_DATA_DIRS") ? QByteArray("/usr/local/share:/usr/share") : qgetenv("XDG_DATA_DIRS");
        qputenv("XDG_DATA_DIRS", usual + ':' + QFile::encodeName(share));
        QApplication::setStyle("breeze");
    }
    QApplication app(argc, argv);
    if (!share.isEmpty())
        QIcon::setThemeName("breeze-dark");
    app.setApplicationName("fleety");
    app.setApplicationDisplayName("Fleety");
    app.setOrganizationName("fleety");
    app.setOrganizationDomain("sidlakkoju.com");
    app.setApplicationVersion(FLEETY_VERSION);
    app.setDesktopFileName("com.sidlakkoju.fleety");
    app.setWindowIcon(QIcon::fromTheme("com.sidlakkoju.fleety"));
    app.setQuitOnLastWindowClosed(false);

    {
        QCommandLineParser parser;
        parser.setApplicationDescription("Shows what your computers are doing.");
        parser.addPositionalArgument("link", "A setup code, fleety://pair?… The app asks before it adds the machine.", "[link]");
        parser.addHelpOption();
        parser.addVersionOption();
        parser.process(app);
        const QStringList rest = parser.positionalArguments();
        if (rest.size() > 1 || (rest.size() == 1 && !looksLikeSetupLink(rest[0]))) {
            fputs("This is not a setup code. It starts with fleety://pair\n", stderr);
            return 2;
        }
    }

    KDBusService service(KDBusService::Unique);
    const QString firstLink = linkIn(app.arguments());
    for (int i = 1; i < argc; ++i)
        std::memset(argv[i], 0, std::strlen(argv[i]));

    auto *schemes = KColorSchemeManager::instance();
    schemes->setAutosaveChanges(false);
    schemes->activateScheme(schemes->indexForSchemeId("BreezeDark"));

    AppSettings settings;
    Vault *vault = nullptr;
#ifdef FLEETY_DEBUG
    vault = Debug::vault(&app);
#endif
    if (!vault)
        vault = new WalletVault("com.sidlakkoju.fleety", QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/fleety", &app);
    AgentClient remote;
    LocalAgent local(LocalAgent::findProgram());
    Source *localSource = &local;
#ifdef FLEETY_DEBUG
    if (qEnvironmentVariableIsSet("FLEET_DEBUG_NO_LOCAL"))
        localSource = nullptr;
#endif
    FleetModel model(vault, &settings, &remote, localSource, LocalAgent::machine(), LocalAgent::hosts());
    model.setHosts(&LocalAgent::hosts);
    model.load();
    Setup setup(LocalAgent::findProgram(), &settings);

    Units units;
    Palette palette;
    qmlRegisterSingletonInstance("Fleety.Core", 1, 0, "Fleet", &model);
    qmlRegisterSingletonInstance("Fleety.Core", 1, 0, "Settings", &settings);
    qmlRegisterSingletonInstance("Fleety.Core", 1, 0, "Setup", &setup);
    qmlRegisterSingletonInstance("Fleety.Core", 1, 0, "Units", &units);
    qmlRegisterSingletonInstance("Fleety.Core", 1, 0, "Colors", &palette);
    qmlRegisterUncreatableType<MachineState>("Fleety.Core", 1, 0, "MachineState", {});
    qmlRegisterUncreatableType<Pairing>("Fleety.Core", 1, 0, "Pairing", {});
    qmlRegisterType<DotGraph>("Fleety.Core", 1, 0, "DotGraph");
    qmlRegisterType<BlockMeter>("Fleety.Core", 1, 0, "BlockMeter");
    qmlRegisterType<HistoryChart>("Fleety.Core", 1, 0, "HistoryChart");
    qmlRegisterType<PanelColumns>("Fleety.Core", 1, 0, "PanelColumns");

    int status = 1;
    {
        QQmlApplicationEngine engine;
        engine.loadFromModule("Fleety", "Main");
        if (engine.rootObjects().isEmpty())
            return 1;
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        auto *panel = window->property("panel").value<QQuickWindow *>();

        ScreenLock lock;
        Visibility visibility(window, &lock);
        QObject::connect(&visibility, &Visibility::changed, &model, &FleetModel::setWindowIsVisible);
        model.setWindowIsVisible(visibility.isVisible());

        Tray tray(&model, &settings, panel, &lock);
        const auto open = [window] { raise(window); };
        QObject::connect(&tray, &Tray::openWanted, window, open);
        QObject::connect(&tray, &Tray::settingsWanted, window, [window] { QMetaObject::invokeMethod(window, "showSettings"); });
        QObject::connect(&tray, &Tray::quitWanted, &app, &QCoreApplication::quit);
        QObject::connect(window, SIGNAL(openWanted()), &tray, SIGNAL(openWanted()));
        QObject::connect(window, SIGNAL(quitWanted()), &app, SLOT(quit()));
        QObject::connect(&model, &FleetModel::attentionWanted, window, open);
        QObject::connect(window, &QWindow::visibleChanged, &app, [&](bool isVisible) {
            if (!isVisible && !tray.keepsRunning())
                app.quit();
        });
        QObject::connect(&service, &KDBusService::activateRequested, &model, [&model, open](const QStringList &arguments, const QString &) {
            const QString link = linkIn(arguments);
            if (link.isEmpty())
                open();
            else
                model.openLink(link);
        });
        QObject::connect(&service, &KDBusService::openRequested, &model, [&model](const QList<QUrl> &urls) {
            if (!urls.isEmpty())
                model.openLink(urls.first().toString(QUrl::FullyEncoded));
        });

        QObject::connect(&setup, &Setup::wanted, &model, [&model] {
            if (model.sheet().isEmpty())
                model.showSheet("setup");
        });
        QObject::connect(&setup, &Setup::finished, &model, [&model](const QString &action) {
            if (action.startsWith("ai-") || action.startsWith("monitoring-"))
                model.reload();
        });

        window->show();
        if (!firstLink.isEmpty())
            model.openLink(firstLink);
        if (localSource)
            setup.start();
#ifdef FLEETY_DEBUG
        QObject::connect(window, SIGNAL(panelWanted()), &tray, SLOT(showPanel()));
        Debug::apply(&model, &engine);
#endif
        status = app.exec();
        model.setPanelIsVisible(false);
        model.setWindowIsVisible(false);
    }
    return status;
}
