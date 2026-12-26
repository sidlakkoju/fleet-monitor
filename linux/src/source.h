#pragma once

#include "agentproblem.h"
#include "machine.h"
#include "sample.h"

#include <QObject>
#include <functional>

using JsonReply = std::function<void(const std::expected<QJsonObject, AgentProblem> &)>;

class LiveStream : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

signals:
    void received(const Sample &sample);
    void dropped(const AgentProblem &problem);
};

class Source : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

    virtual void get(const Machine &machine, const QString &path, const QUrlQuery &query, QObject *context, const JsonReply &reply) = 0;
    virtual LiveStream *stream(const Machine &machine, int interval, QObject *parent) = 0;
    virtual void rest() {}
};

class Backoff {
public:
    Backoff(double base, double limit) : m_base(base), m_limit(limit) {}

    double fail()
    {
        const double pause = std::min(m_base * (1 << std::min(m_failures, 16)), m_limit);
        ++m_failures;
        return pause;
    }
    void reset() { m_failures = 0; }

private:
    double m_base;
    double m_limit;
    int m_failures = 0;
};
