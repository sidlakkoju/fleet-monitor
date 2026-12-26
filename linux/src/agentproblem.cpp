#include "agentproblem.h"

AgentProblem AgentProblem::fromStatus(int status)
{
    if (status >= 200 && status < 300)
        return {};
    if (status == 401 || status == 403)
        return {BadToken, {}};
    if (status == 404)
        return agent(QStringLiteral("It is too old for this screen. Update fleet-agent there."));
    return agent(QStringLiteral("It replied with HTTP %1.").arg(status));
}

AgentProblem AgentProblem::fromReply(QNetworkReply::NetworkError error, int status)
{
    if (status > 0)
        return fromStatus(status);
    switch (error) {
    case QNetworkReply::NoError: return agent(QStringLiteral("It did not reply like a Fleety agent."));
    case QNetworkReply::TimeoutError:
    case QNetworkReply::OperationCanceledError: return {NoAnswer, {}};
    case QNetworkReply::ConnectionRefusedError: return {Refused, {}};
    case QNetworkReply::HostNotFoundError: return {UnknownName, {}};
    case QNetworkReply::TemporaryNetworkFailureError:
    case QNetworkReply::NetworkSessionFailedError: return {Offline, {}};
    case QNetworkReply::ProtocolFailure:
    case QNetworkReply::ProtocolUnknownError: return agent(QStringLiteral("It did not reply like a Fleety agent."));
    default: return {Dropped, {}};
    }
}

QString AgentProblem::title() const
{
    switch (kind) {
    case None: return {};
    case BadToken: return QStringLiteral("Token rejected");
    case Agent: return QStringLiteral("Agent error");
    case Blocked: return QStringLiteral("Address blocked");
    default: return QStringLiteral("Unreachable");
    }
}

QString AgentProblem::text() const
{
    switch (kind) {
    case None: return {};
    case NoAnswer: return QStringLiteral("No answer. The machine may be off or asleep.");
    case Refused: return QStringLiteral("Nothing is listening. The agent may not be running.");
    case UnknownName: return QStringLiteral("Name not found. Check the name and that Tailscale is on.");
    case Offline: return QStringLiteral("This computer has no connection.");
    case Dropped: return QStringLiteral("The connection dropped.");
    case BadToken: return QStringLiteral("Check the token for this machine in Settings.");
    case Agent: return QStringLiteral("The machine answered, but the agent failed. ") + detail;
    case Blocked: return QStringLiteral("Fleety allows only Tailscale addresses.");
    }
    return {};
}
