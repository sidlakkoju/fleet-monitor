#pragma once

#include "machine.h"
#include "processorder.h"
#include "sample.h"
#include "timeseries.h"

#include <QObject>
#include <QTimer>

class MachineState : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString id READ id CONSTANT)
    Q_PROPERTY(bool isLocal READ isLocal CONSTANT)
    Q_PROPERTY(QString name READ name NOTIFY machineChanged)
    Q_PROPERTY(QString address READ address NOTIFY machineChanged)
    Q_PROPERTY(bool hasSample READ hasSample NOTIFY changed)
    Q_PROPERTY(bool hasLive READ hasLive NOTIFY changed)
    Q_PROPERTY(bool isOnline READ isOnline NOTIFY changed)
    Q_PROPERTY(bool isStale READ isStale NOTIFY changed)
    Q_PROPERTY(bool hasProblem READ hasProblem NOTIFY changed)
    Q_PROPERTY(QString problemTitle READ problemTitle NOTIFY changed)
    Q_PROPERTY(QString problemText READ problemText NOTIFY changed)
    Q_PROPERTY(QString statusText READ statusText NOTIFY changed)
    Q_PROPERTY(double receivedAt READ receivedAt NOTIFY changed)
    Q_PROPERTY(QVariantMap sample READ sample NOTIFY changed)
    Q_PROPERTY(QVariantMap live READ live NOTIFY changed)
    Q_PROPERTY(int revision READ revision NOTIFY changed)
    Q_PROPERTY(QString processKey READ processKey WRITE setProcessKey NOTIFY changed)

public:
    static constexpr double freshFor = 10;

    explicit MachineState(const Machine &machine, QObject *parent = nullptr);

    const Machine &machine() const { return m_machine; }
    void setMachine(const Machine &machine);

    void receive(const Sample &sample);
    void fail(const AgentProblem &problem);
    void resume();
    void forget();

    QString id() const { return m_machine.id; }
    bool isLocal() const { return m_machine.isLocal(); }
    QString name() const { return m_machine.name; }
    QString address() const { return isLocal() ? QStringLiteral("this computer") : m_machine.address.text(); }
    bool hasSample() const { return !m_sample.isEmpty(); }
    bool hasLive() const { return !m_live.isEmpty(); }
    bool isOnline() const { return hasSample() && !m_problem && !m_isStale; }
    bool isStale() const { return m_isStale; }
    bool hasProblem() const { return bool(m_problem); }
    const AgentProblem &problem() const { return m_problem; }
    QString problemTitle() const { return m_problem.title(); }
    QString problemText() const { return m_problem.text(); }
    QString statusText() const;
    double receivedAt() const { return m_receivedAt; }
    const QVariantMap &sample() const { return m_sample; }
    const QVariantMap &live() const { return m_live; }
    int revision() const { return m_revision; }
    QString processKey() const { return m_processKey; }
    void setProcessKey(const QString &key);

    Q_INVOKABLE TimeSeries series(const QString &track) const { return m_history[track]; }
    Q_INVOKABLE QVariantList processes(const QString &filter) const { return m_processes.filtered(filter); }

signals:
    void changed();
    void machineChanged();

private:
    void touch();
    void sortProcesses();

    Machine m_machine;
    QVariantMap m_sample;
    QVariantMap m_live;
    double m_liveTime = 0;
    double m_receivedAt = 0;
    AgentProblem m_problem;
    bool m_isStale = false;
    LiveHistory m_history;
    ProcessOrder m_processes;
    QString m_processKey = QStringLiteral("cpu");
    int m_revision = 0;
};
