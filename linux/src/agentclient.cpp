#include "agentclient.h"

#include <QNetworkProxy>

AgentClient::AgentClient(QObject *parent) : Source(parent)
{
    harden(m_network);
}

void AgentClient::harden(QNetworkAccessManager &network)
{
    network.setRedirectPolicy(QNetworkRequest::ManualRedirectPolicy);
    network.setProxy(QNetworkProxy::NoProxy);
}

QNetworkRequest AgentClient::request(const Machine &machine, const QString &scheme, const QString &path, const QUrlQuery &query)
{
    QNetworkRequest request(machine.address.url(scheme, path, query));
    request.setRawHeader("Authorization", "Bearer " + machine.token.toLatin1());
    request.setHeader(QNetworkRequest::UserAgentHeader, "Fleety");
    request.setAttribute(QNetworkRequest::CookieLoadControlAttribute, QNetworkRequest::Manual);
    request.setAttribute(QNetworkRequest::CookieSaveControlAttribute, QNetworkRequest::Manual);
    request.setAttribute(QNetworkRequest::AuthenticationReuseAttribute, QNetworkRequest::Manual);
    return request;
}

void AgentClient::get(const Machine &machine, const QString &path, const QUrlQuery &query, QObject *context, const JsonReply &reply)
{
    if (!MachineAddress::make(machine.address.host, machine.address.port)) {
        QTimer::singleShot(0, context, [reply] { reply(std::unexpected(AgentProblem{AgentProblem::Blocked, {}})); });
        return;
    }
    QNetworkRequest request = AgentClient::request(machine, "http", path, query);
    request.setTransferTimeout(timeout);
    QNetworkReply *answer = m_network.get(request);
    connect(answer, &QNetworkReply::downloadProgress, answer, [answer](qint64 received) {
        if (received > maxReplyLength)
            answer->abort();
    });
    connect(answer, &QNetworkReply::finished, answer, &QObject::deleteLater);
    const auto finished = connect(answer, &QNetworkReply::finished, context, [answer, reply] {
        const int status = answer->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status != 200)
            reply(std::unexpected(AgentProblem::fromReply(answer->error(), status)));
        else if (answer->error() != QNetworkReply::NoError)
            reply(std::unexpected(AgentProblem::fromReply(answer->error(), 0)));
        else
            reply(decodeReply(answer->readAll()));
    });
    connect(context, &QObject::destroyed, answer, [answer, finished] {
        disconnect(finished);
        answer->abort();
    });
}

LiveStream *AgentClient::stream(const Machine &machine, int interval, QObject *parent)
{
    return new SocketStream(this, machine, interval, parent);
}

void AgentClient::rest()
{
    m_network.clearConnectionCache();
}

SocketStream::SocketStream(AgentClient *client, const Machine &machine, int interval, QObject *parent)
    : LiveStream(parent), m_client(client), m_machine(machine), m_interval(interval)
{
    m_socket.setProxy(QNetworkProxy::NoProxy);
    m_socket.setMaxAllowedIncomingMessageSize(AgentClient::maxReplyLength);
    m_watchdog.setSingleShot(true);
    m_retry.setSingleShot(true);
    connect(&m_retry, &QTimer::timeout, this, &SocketStream::open);
    connect(&m_watchdog, &QTimer::timeout, this, [this] { fail({AgentProblem::NoAnswer, {}}); });
    connect(&m_socket, &QWebSocket::connected, this, [this] { m_wasConnected = true; });
    connect(&m_socket, &QWebSocket::textMessageReceived, this, [this](const QString &text) {
        if (!m_isOpen)
            return;
        const auto sample = Sample::decode(text.toUtf8());
        if (!sample) {
            fail(sample.error());
            return;
        }
        m_backoff.reset();
        m_watchdog.start(m_interval * 4 + 4000);
        emit received(*sample);
    });
    const auto lost = [this] {
        if (!m_isOpen)
            return;
        if (m_wasConnected)
            fail({AgentProblem::Dropped, {}});
        else
            explain();
    };
    connect(&m_socket, &QWebSocket::errorOccurred, this, lost);
    connect(&m_socket, &QWebSocket::disconnected, this, lost);
    m_retry.start(0);
}

SocketStream::~SocketStream()
{
    m_isOpen = false;
    m_socket.disconnect(this);
    m_socket.close(QWebSocketProtocol::CloseCodeGoingAway);
    m_socket.abort();
}

void SocketStream::open()
{
    m_isOpen = true;
    m_wasConnected = false;
    QUrlQuery query;
    query.addQueryItem("detail", "1");
    query.addQueryItem("interval", QString::number(m_interval));
    if (!MachineAddress::make(m_machine.address.host, m_machine.address.port)) {
        fail({AgentProblem::Blocked, {}});
        return;
    }
    m_watchdog.start(8000);
    m_socket.open(AgentClient::request(m_machine, "ws", "/v1/stream", query));
}

void SocketStream::fail(const AgentProblem &problem)
{
    m_isOpen = false;
    m_watchdog.stop();
    m_socket.abort();
    m_retry.start(int(m_backoff.fail() * 1000));
    emit dropped(problem);
}

void SocketStream::explain()
{
    m_isOpen = false;
    m_watchdog.stop();
    m_socket.abort();
    m_client->get(m_machine, "/v1/status", {}, this, [this](const auto &answer) {
        if (answer)
            fail({AgentProblem::Dropped, {}});
        else
            fail(answer.error());
    });
}
