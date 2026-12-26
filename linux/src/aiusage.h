#pragma once

#include "historystore.h"

class AIUsageStore : public QObject {
    Q_OBJECT
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    static constexpr double freshFor = 15 * 60;

    struct Answer {
        QString machine;
        QJsonObject usage;
    };

    using QObject::QObject;

    void put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer);
    int revision() const { return m_revision; }

    bool hasAccounts(const QList<MachineState *> &states) const;
    QVariantList rows(const QList<MachineState *> &states, double now) const;
    QVariantMap page(const QList<MachineState *> &states, const QString &range, double now) const;

    static bool isValid(const QJsonObject &usage);
    static QVariantList merge(const QList<Answer> &answers, double now);
    static QString problemText(const QString &problem, const QString &provider, const QString &name);

signals:
    void changed();

private:
    QList<Answer> answers(const QList<MachineState *> &states, const QString &range) const;

    QHash<QString, QJsonObject> m_latest;
    QHash<QString, QJsonObject> m_logged;
    QHash<QString, AgentProblem> m_problems;
    int m_revision = 0;
};
