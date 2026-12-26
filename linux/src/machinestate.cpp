#include "machinestate.h"

#include <QDateTime>

namespace {

double now() { return double(QDateTime::currentMSecsSinceEpoch()) / 1000; }

}

MachineState::MachineState(const Machine &machine, QObject *parent) : QObject(parent), m_machine(machine) {}

void MachineState::setMachine(const Machine &machine)
{
    const bool moved = machine.address != m_machine.address || machine.token != m_machine.token;
    m_machine = machine;
    emit machineChanged();
    if (moved)
        forget();
}

void MachineState::receive(const Sample &sample)
{
    m_sample = sample.data;
    if (sample.detail) {
        m_live = sample.data;
        m_liveTime = sample.time;
        sortProcesses();
    }
    m_history.record(sample);
    m_receivedAt = now();
    m_problem = {};
    m_isStale = false;
    touch();
}

void MachineState::fail(const AgentProblem &problem)
{
    m_problem = problem;
    m_isStale = hasSample();
    touch();
}

void MachineState::resume()
{
    if (hasSample() && !m_isStale && now() - m_receivedAt > freshFor) {
        m_isStale = true;
        touch();
    }
}

void MachineState::forget()
{
    m_sample.clear();
    m_live.clear();
    m_receivedAt = 0;
    m_problem = {};
    m_isStale = false;
    m_history = {};
    m_processes = {};
    touch();
}

QString MachineState::statusText() const
{
    if (isOnline())
        return QStringLiteral("online");
    if (!m_problem)
        return hasSample() ? QStringLiteral("stale") : QStringLiteral("connecting");
    return m_problem.kind == AgentProblem::BadToken || m_problem.kind == AgentProblem::Agent ? QStringLiteral("error") : QStringLiteral("offline");
}

void MachineState::setProcessKey(const QString &key)
{
    if (key == m_processKey)
        return;
    m_processKey = key;
    sortProcesses();
    touch();
}

void MachineState::sortProcesses()
{
    const QVariant procs = m_live.value("procs");
    if (procs.isValid())
        m_processes.update(procs.toMap()["top"].toList(), m_processKey, m_liveTime);
}

void MachineState::touch()
{
    ++m_revision;
    emit changed();
}
