#pragma once

#include "historystore.h"

class TokenStore : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

    void put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer);
    bool isScanning(const QList<MachineState *> &states, const QString &range) const;
    QVariantMap page(const QList<MachineState *> &states, const QString &range) const;

    static bool isValid(const QJsonObject &usage);

signals:
    void changed();

private:
    QHash<QString, QJsonObject> m_loaded;
    QHash<QString, AgentProblem> m_problems;
};
