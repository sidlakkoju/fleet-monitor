#include "setup.h"

#include "appimage.h"

#include <QDesktopServices>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>
#include <QVersionNumber>
#include <algorithm>

Setup::Setup(const QString &program, AppSettings *settings, QObject *parent) : QObject(parent), m_program(program), m_settings(settings)
{
    m_process.setStandardErrorFile(QProcess::nullDevice());
    connect(&m_process, &QProcess::finished, this, &Setup::finish);
    connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            finish();
    });
    m_watch.setInterval(3000);
    connect(&m_watch, &QTimer::timeout, this, [this] {
        if (m_process.state() == QProcess::NotRunning)
            run({}, {"status"});
    });
    m_pairingEnd.setSingleShot(true);
    connect(&m_pairingEnd, &QTimer::timeout, this, [this] {
        m_pairing.clear();
        emit changed();
    });
}

Setup::~Setup()
{
    m_process.disconnect(this);
    if (m_process.state() != QProcess::NotRunning)
        m_process.waitForFinished(1000);
}

void Setup::start()
{
    run({}, {"status"});
}

void Setup::setIsWatching(bool watches)
{
    if (watches == m_watch.isActive())
        return;
    if (watches) {
        m_watch.start();
        run({}, {"status"});
    } else {
        m_watch.stop();
        m_pairing.clear();
        m_problem.clear();
    }
    emit changed();
}

QString Setup::aiTools() const
{
    const QStringList tools = m_status["ai"].toMap()["tools"].toStringList();
    return tools.isEmpty() ? QStringLiteral("No Claude Code, Codex or Grok Build login found.") : "Found " + tools.join(", ") + ".";
}

void Setup::updateSteps()
{
    if (const QVariantList steps = findSteps(); steps != m_steps) {
        m_steps = steps;
        emit stepsChanged();
    }
}

QVariantList Setup::findSteps() const
{
    QVariantList steps;
    const auto add = [&](const QString &id, const QString &text, const QString &button) {
        steps.append(QVariantMap{{"id", id}, {"text", text}, {"button", button}});
    };
    if (!isReady())
        return steps;
    if (AppImage::canInstall())
        add("menu", "Add Fleety to your applications menu.", "Add");
    if (!canMonitor())
        add("systemd", "Background monitoring needs a systemd user session, which this computer does not have.", {});
    if (!monitors())
        return steps;
    if (const QString tailscale = m_status["tailscale"].toString(); tailscale == "missing")
        add("tailscale", "Install Tailscale to reach this computer from your other devices.", "Get Tailscale");
    else if (tailscale == "disconnected")
        add("tailscale", "Connect Tailscale to reach this computer from your other devices.", {});
    if (m_status["access"] == "needed")
        add("access", "Allow Fleety to read the power sensors. Asks for your password once.", "Allow");
    return steps;
}

void Setup::setMonitors(bool on)
{
    if (on == monitors())
        return;
    if (on)
        run("monitoring", {"monitoring-on"});
    else
        run("monitoring", m_status["ai"].toMap()["on"].toBool() ? QStringList{"ai-off", "monitoring-off"} : QStringList{"monitoring-off"});
}

void Setup::setReadsAI(bool on)
{
    if (on == readsAI())
        return;
    if (!on)
        run("ai", {"ai-off"});
    else
        run("ai", monitors() ? QStringList{"ai-on"} : QStringList{"monitoring-on", "ai-on"});
}

void Setup::take(const QString &step)
{
    if (step == "tailscale") {
        QDesktopServices::openUrl(QUrl("https://tailscale.com/download/linux"));
    } else if (step == "menu") {
        m_problem = AppImage::install();
        updateSteps();
        emit changed();
    } else if (step == "access") {
        run("access", {"access"});
    }
}

void Setup::showCode()
{
    run("pair", {"pair"});
}

void Setup::run(const QString &from, const QStringList &actions)
{
    if (!from.isEmpty()) {
        if (!m_busy.isEmpty())
            return;
        m_busy = from;
        m_problem.clear();
    }
    for (const QString &action : actions)
        m_queue.enqueue({action, from});
    emit changed();
    next();
}

void Setup::next()
{
    if (m_process.state() != QProcess::NotRunning || m_queue.isEmpty())
        return;
    m_current = m_queue.dequeue();
    m_process.start(m_program, {"-setup", m_current.name});
}

void Setup::finish()
{
    const Action action = m_current;
    const QVariantMap status = QJsonDocument::fromJson(m_process.readAllStandardOutput()).object().toVariantMap();
    const bool isUsable = status["v"].toInt() == 1;
    if (isUsable)
        m_status = status;
    updateSteps();
    if (!action.from.isEmpty()) {
        const QString error = isUsable ? status["error"].toString() : QStringLiteral("Its part that sets up this computer did not answer. Install Fleety again.");
        if (!error.isEmpty()) {
            m_problem = error == "cancelled" ? QString() : error;
            m_queue.removeIf([&](const Action &a) { return a.from == action.from; });
        }
    }
    if (isUsable && action.name == "pair" && status.contains("pairing")) {
        m_pairing = status["pairing"].toMap();
        m_pairingEnd.start(m_pairing["secs"].toInt() * 1000);
    }
    const bool isLast = std::ranges::none_of(m_queue, [&](const Action &a) { return a.from == action.from; });
    if (!action.from.isEmpty() && isLast)
        m_busy.clear();
    emit changed();
    emit finished(action.name);
    if (isUsable && !m_hasGreeted)
        greet();
    QTimer::singleShot(0, this, &Setup::next);
}

void Setup::greet()
{
    m_hasGreeted = true;
    const QVariantMap agent = monitoring();
    if (agent["byApp"].toBool() && monitors()) {
        const auto installed = QVersionNumber::fromString(agent["version"].toString()), brought = QVersionNumber::fromString(m_status["version"].toString());
        if (!installed.isNull() && brought > installed)
            run("monitoring", {"monitoring-on"});
        return;
    }
    if (!monitors() && !m_settings->hasSeenSetup()) {
        m_settings->setHasSeenSetup(true);
        emit wanted();
    }
}
