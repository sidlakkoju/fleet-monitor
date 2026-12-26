#include "pairing.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkProxy>
#include <QPointer>
#include <algorithm>

PairingProblem PairingProblem::fromStatus(int status, const QString &reason, const QByteArray &retryAfter)
{
    switch (status) {
    case 401:
    case 404:
    case 405: return {OldAgent};
    case 403: return {Wrong};
    case 410: return {reason == "used" ? Used : Expired};
    case 429: {
        bool ok = false;
        const int seconds = retryAfter.trimmed().toInt(&ok);
        return {SlowDown, ok ? std::clamp(seconds, 1, 3600) : 60};
    }
    case 400:
    case 415: return {Refused};
    default: return {status >= 500 && status < 600 ? Failed : BadReply};
    }
}

QString PairingProblem::title() const
{
    switch (kind) {
    case Expired: return QStringLiteral("Setup code expired");
    case Used: return QStringLiteral("Setup code already used");
    case Wrong: return QStringLiteral("Setup code not accepted");
    case SlowDown: return QStringLiteral("Too many tries");
    case Unreachable: return QStringLiteral("Machine not reached");
    case OldAgent: return QStringLiteral("The agent is too old");
    case Refused: return QStringLiteral("Request not accepted");
    case Failed: return QStringLiteral("The agent had an error");
    case ReplyLost: return QStringLiteral("No reply");
    case BadReply: return QStringLiteral("Unexpected reply");
    case NotSaved: return QStringLiteral("Not saved");
    case Locked: return QStringLiteral("Wallet not available");
    }
    return {};
}

QString PairingProblem::text() const
{
    switch (kind) {
    case Expired: return QStringLiteral("A setup code works for 10 minutes.");
    case Used: return QStringLiteral("Each setup code works once.");
    case Wrong: return QStringLiteral("The code is wrong, or a newer one replaced it.");
    case SlowDown: return QStringLiteral("The machine takes no setup codes for now.");
    case Unreachable:
        if (reason == AgentProblem::Offline)
            return QStringLiteral("This computer has no connection. The code was not used.");
        if (reason == AgentProblem::Refused)
            return QStringLiteral("Nothing is listening at this address. The agent may not be running. The code was not used.");
        return QStringLiteral("Is Tailscale connected on this computer? The machine may also be off or asleep. The code was not used.");
    case OldAgent: return QStringLiteral("The agent on this machine does not know setup codes. Update it first.");
    case Refused: return QStringLiteral("The app and the agent do not understand each other. Update both.");
    case Failed: return QStringLiteral("The machine answered, but could not finish. The code may be used up.");
    case ReplyLost: return QStringLiteral("The machine got the request, but its answer did not arrive. The code may be used up.");
    case BadReply: return QStringLiteral("The answer did not look like one from a Fleety agent.");
    case NotSaved: return QStringLiteral("The machine accepted the code, but this computer could not save the token. The code is used up.");
    case Locked: return QStringLiteral("Unlock the wallet and try again. The code was not used.");
    }
    return {};
}

PairingResult readPairingReply(const QByteArray &body, int status, const QByteArray &retryAfter)
{
    const QJsonObject json = QJsonDocument::fromJson(body).object();
    if (status != 200)
        return std::unexpected(PairingProblem::fromStatus(status, json["error"].toString(), retryAfter));
    const QString token = json["token"].toString();
    if (json["v"].toInt() != 1 || !Machine::isValidToken(token))
        return std::unexpected(PairingProblem{PairingProblem::BadReply});
    return PairingReply{Machine::cleanName(json["name"].toString()), token};
}

void PairingExchange::start(const PairingLink &link)
{
    m_received.clear();
    m_wasSent = false;
    m_socket = new QTcpSocket(this);
    m_socket->setProxy(QNetworkProxy::NoProxy);
    m_timer.setSingleShot(true);
    m_timer.callOnTimeout(this, [this] {
        finish(std::unexpected(m_wasSent ? PairingProblem{PairingProblem::ReplyLost}
                                         : PairingProblem{PairingProblem::Unreachable, 0, AgentProblem::NoAnswer}));
    });
    connect(m_socket, &QTcpSocket::connected, this, [this, link] {
        const QByteArray body = QJsonDocument(QJsonObject{{"code", link.code}}).toJson(QJsonDocument::Compact);
        m_socket->write("POST /v1/pair HTTP/1.0\r\nHost: " + link.address.fullText().toLatin1()
                        + "\r\nContent-Type: application/json\r\nContent-Length: " + QByteArray::number(body.size()) + "\r\n\r\n" + body);
        m_wasSent = true;
    });
    connect(m_socket, &QTcpSocket::readyRead, this, [this] { read(false); });
    connect(m_socket, &QTcpSocket::errorOccurred, this, [this](QAbstractSocket::SocketError error) {
        if (m_wasSent) {
            read(true);
            return;
        }
        const auto reason = error == QAbstractSocket::ConnectionRefusedError ? AgentProblem::Refused
            : error == QAbstractSocket::HostNotFoundError                    ? AgentProblem::UnknownName
            : error == QAbstractSocket::NetworkError                         ? AgentProblem::Offline
                                                                             : AgentProblem::NoAnswer;
        finish(std::unexpected(PairingProblem{PairingProblem::Unreachable, 0, reason}));
    });
    m_timer.start(timeout);
    m_socket->connectToHost(link.address.host, quint16(link.address.port));
}

void PairingExchange::read(bool isClosed)
{
    m_received += m_socket->readAll();
    const PairingProblem bad{PairingProblem::BadReply};
    const qsizetype end = m_received.indexOf("\r\n\r\n");
    if (end < 0) {
        if (m_received.size() > maxReplyLength)
            finish(std::unexpected(bad));
        else if (isClosed)
            finish(std::unexpected(PairingProblem{PairingProblem::ReplyLost}));
        return;
    }
    const QList<QByteArray> lines = m_received.first(end).split('\n');
    const QByteArray body = m_received.sliced(end + 4);
    qint64 length = -1;
    QByteArray retryAfter;
    for (const QByteArray &line : lines) {
        const qsizetype colon = line.indexOf(':');
        const QByteArray key = line.first(std::max<qsizetype>(colon, 0)).trimmed().toLower(), value = line.sliced(colon + 1).trimmed();
        if (key == "content-length")
            length = value.toLongLong();
        else if (key == "retry-after")
            retryAfter = value;
    }
    if (body.size() > maxReplyLength || length > maxReplyLength || !lines[0].startsWith("HTTP/1.")) {
        finish(std::unexpected(bad));
        return;
    }
    if (length >= 0 && body.size() >= length)
        finish(readPairingReply(body.first(length), lines[0].split(' ').value(1).trimmed().toInt(), retryAfter));
    else if (isClosed && length < 0)
        finish(readPairingReply(body, lines[0].split(' ').value(1).trimmed().toInt(), retryAfter));
    else if (isClosed)
        finish(std::unexpected(PairingProblem{PairingProblem::ReplyLost}));
}

void PairingExchange::finish(const PairingResult &result)
{
    m_timer.stop();
    m_timer.disconnect(this);
    m_socket->disconnect(this);
    m_socket->abort();
    m_socket->deleteLater();
    emit finished(result);
}

Pairing::Pairing(const PairingLink &link, PairingExchange *exchange, std::function<bool()> isReady, Save save, QObject *parent)
    : QObject(parent), m_link(link), m_exchange(exchange), m_isReady(std::move(isReady)), m_save(std::move(save))
{
    exchange->setParent(this);
    connect(exchange, &PairingExchange::finished, this, &Pairing::finish);
    m_countdown.setInterval(500);
    connect(&m_countdown, &QTimer::timeout, this, [this] {
        if (secondsLeft() == 0)
            m_countdown.stop();
        emit changed();
    });
}

QString Pairing::phase() const
{
    switch (m_phase) {
    case Phase::Ready: return QStringLiteral("ready");
    case Phase::Working: return QStringLiteral("working");
    case Phase::Done: return QStringLiteral("done");
    case Phase::Cancelled: return QStringLiteral("cancelled");
    case Phase::Failed: return QStringLiteral("failed");
    }
    return {};
}

int Pairing::secondsLeft() const
{
    if (!m_retryAt.isValid())
        return 0;
    return int(std::max<qint64>(0, (QDateTime::currentDateTimeUtc().msecsTo(m_retryAt) + 999) / 1000));
}

void Pairing::set(Phase phase, const PairingProblem &problem)
{
    m_phase = phase;
    m_problem = problem;
    emit changed();
}

void Pairing::start()
{
    if (m_phase != Phase::Ready && !(canTryAgain() && secondsLeft() == 0))
        return;
    if (!m_isReady()) {
        set(Phase::Failed, {PairingProblem::Locked});
        return;
    }
    m_retryAt = {};
    set(Phase::Working);
    m_exchange->start(m_link);
}

void Pairing::cancel()
{
    if (m_phase != Phase::Done)
        set(Phase::Cancelled);
}

void Pairing::finish(const PairingResult &result)
{
    if (m_phase != Phase::Working)
        return;
    if (!result) {
        if (result.error().seconds > 0) {
            m_retryAt = QDateTime::currentDateTimeUtc().addSecs(result.error().seconds);
            m_countdown.start();
        }
        set(Phase::Failed, result.error());
        return;
    }
    set(Phase::Done);
    m_save(*result, [this, alive = QPointer(this)](bool saved) {
        if (alive && !saved)
            set(Phase::Failed, {PairingProblem::NotSaved});
    });
}
