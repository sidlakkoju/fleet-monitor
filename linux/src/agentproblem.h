#pragma once

#include <QNetworkReply>
#include <QString>

struct AgentProblem {
    enum Kind { None, NoAnswer, Refused, UnknownName, Offline, Dropped, BadToken, Agent, Blocked };

    Kind kind = None;
    QString detail;

    static AgentProblem fromStatus(int status);
    static AgentProblem fromReply(QNetworkReply::NetworkError error, int status);
    static AgentProblem agent(const QString &detail) { return {Agent, detail}; }
    static AgentProblem unreadable() { return agent(QStringLiteral("It sent data this app cannot read.")); }

    QString title() const;
    QString text() const;
    bool isUnreachable() const { return kind >= NoAnswer && kind <= Dropped; }
    explicit operator bool() const { return kind != None; }

    bool operator==(const AgentProblem &) const = default;
};
