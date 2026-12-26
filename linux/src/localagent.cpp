#include "localagent.h"

#include <QCoreApplication>
#include <QFileInfo>
#include <QHostAddress>
#include <QJsonDocument>
#include <QNetworkInterface>
#include <QSysInfo>

LocalAgent::LocalAgent(const QString &program, QObject *parent) : Source(parent), m_program(program)
{
    m_process.setProgram(program);
    m_process.setArguments({"-local"});
    m_process.setStandardErrorFile(QProcess::nullDevice());
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.insert("GOMAXPROCS", "2");
    m_process.setProcessEnvironment(environment);
    connect(&m_process, &QProcess::readyReadStandardOutput, this, &LocalAgent::read);
    connect(&m_process, &QProcess::finished, this, &LocalAgent::failAll);
    connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            failAll();
    });
}

LocalAgent::~LocalAgent()
{
    m_process.disconnect(this);
    if (m_process.state() != QProcess::NotRunning) {
        m_process.closeWriteChannel();
        if (!m_process.waitForFinished(1000))
            m_process.kill();
        m_process.waitForFinished(1000);
    }
}

QString LocalAgent::findProgram()
{
#ifdef FLEETY_DEBUG
    if (const QString program = qEnvironmentVariable("FLEETY_LOCAL_AGENT"); !program.isEmpty())
        return program;
#endif
    const QString folder = QCoreApplication::applicationDirPath();
    for (const QString &path : {folder + "/fleety-local", folder + "/../lib/fleety/fleety-local"}) {
        if (QFileInfo(path).isExecutable())
            return QFileInfo(path).canonicalFilePath();
    }
    return folder + "/../lib/fleety/fleety-local";
}

Machine LocalAgent::machine()
{
    const QString name = QSysInfo::machineHostName().section(u'.', 0, 0);
    return {Machine::localID, name.isEmpty() ? QStringLiteral("This computer") : name, {"localhost"}, {}};
}

QStringList LocalAgent::hosts()
{
    QStringList hosts{QSysInfo::machineHostName().section(u'.', 0, 0).toLower()};
    for (const QHostAddress &address : QNetworkInterface::allAddresses()) {
        if (!address.isLoopback())
            hosts.append(address.toString());
    }
    hosts.removeAll(QString());
    return hosts;
}

bool LocalAgent::ensureRunning()
{
    if (m_process.state() == QProcess::NotRunning)
        m_process.start();
    return m_process.state() != QProcess::NotRunning;
}

int LocalAgent::send(const QString &path, QObject *context, const JsonReply &reply, bool repeats)
{
    const int id = ++m_lastID;
    m_requests.insert(id, {context, reply, repeats});
    if (!ensureRunning()) {
        QTimer::singleShot(0, this, &LocalAgent::failAll);
        return id;
    }
    m_process.write(QJsonDocument(QJsonObject{{"id", id}, {"path", path}}).toJson(QJsonDocument::Compact) + '\n');
    return id;
}

void LocalAgent::cancel(int id)
{
    if (m_requests.remove(id) && m_process.state() == QProcess::Running)
        m_process.write(QJsonDocument(QJsonObject{{"id", id}, {"cancel", true}}).toJson(QJsonDocument::Compact) + '\n');
}

void LocalAgent::read()
{
    while (m_process.canReadLine()) {
        const QJsonObject answer = QJsonDocument::fromJson(m_process.readLine()).object();
        const auto it = m_requests.constFind(answer["id"].toInt());
        if (it == m_requests.cend())
            continue;
        const Request request = *it;
        if (!request.repeats)
            m_requests.erase(it);
        if (!request.context)
            continue;
        const int status = answer["status"].toInt();
        if (status != 200)
            request.reply(std::unexpected(AgentProblem::fromStatus(status)));
        else if (!answer["body"].isObject())
            request.reply(std::unexpected(AgentProblem::unreadable()));
        else
            request.reply(answer["body"].toObject());
    }
}

void LocalAgent::failAll()
{
    const auto requests = std::exchange(m_requests, {});
    const bool isMissing = !QFileInfo(m_program).isExecutable();
    const AgentProblem problem = AgentProblem::agent(isMissing ? QStringLiteral("Its part that reads this computer is missing. Install Fleety again.")
                                                              : QStringLiteral("Its part that reads this computer stopped."));
    for (const Request &request : requests) {
        if (request.context)
            request.reply(std::unexpected(problem));
    }
}

void LocalAgent::get(const Machine &, const QString &path, const QUrlQuery &query, QObject *context, const JsonReply &reply)
{
    const QString target = query.isEmpty() ? path : path + u'?' + query.toString(QUrl::FullyEncoded);
    const int id = send(target, context, reply, false);
    QTimer::singleShot(timeout, this, [this, id] {
        const auto it = m_requests.constFind(id);
        if (it == m_requests.cend())
            return;
        const Request request = *it;
        cancel(id);
        if (request.context)
            request.reply(std::unexpected(AgentProblem{AgentProblem::NoAnswer, {}}));
    });
}

LiveStream *LocalAgent::stream(const Machine &, int interval, QObject *parent)
{
    return new LocalStream(this, interval, parent);
}

LocalStream::LocalStream(LocalAgent *agent, int interval, QObject *parent) : LiveStream(parent), m_agent(agent), m_interval(interval)
{
    m_watchdog.setSingleShot(true);
    m_retry.setSingleShot(true);
    connect(&m_retry, &QTimer::timeout, this, &LocalStream::open);
    connect(&m_watchdog, &QTimer::timeout, this, [this] { fail({AgentProblem::NoAnswer, {}}); });
    m_retry.start(0);
}

LocalStream::~LocalStream()
{
    close();
}

void LocalStream::open()
{
    if (!m_agent)
        return;
    m_watchdog.start(8000);
    m_request = m_agent->send(QStringLiteral("/v1/stream?detail=1&interval=%1").arg(m_interval), this, [this](const auto &answer) {
        if (!answer) {
            fail(answer.error());
            return;
        }
        const auto sample = Sample::decode(*answer);
        if (!sample) {
            fail(sample.error());
            return;
        }
        m_backoff.reset();
        m_watchdog.start(m_interval * 4 + 4000);
        emit received(*sample);
    }, true);
}

void LocalStream::close()
{
    m_watchdog.stop();
    if (m_agent && m_request)
        m_agent->cancel(m_request);
    m_request = 0;
}

void LocalStream::fail(const AgentProblem &problem)
{
    close();
    m_retry.start(int(m_backoff.fail() * 1000));
    emit dropped(problem);
}
