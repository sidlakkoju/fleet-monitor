#pragma once

#include "machinestate.h"

#include <QColor>
#include <QHash>
#include <QJsonObject>
#include <QObject>

struct HistoryTrack {
    struct Point {
        double start, end, value;
        double middle() const { return start + (end - start) / 2; }
        bool operator==(const Point &) const = default;
    };

    QString id;
    QString name;
    QColor color;
    bool isEstimate = false;
    double average = -1;
    QList<Point> points;
    bool isDashed = false;

    double sum() const;
    QList<QList<Point>> runs() const;
    const Point *at(double time) const;
    QVariantMap toMap() const;
    static HistoryTrack fromMap(const QVariantMap &map);
};

class HistoryStore : public QObject {
    Q_OBJECT
    Q_PROPERTY(int revision READ revision NOTIFY changed)

public:
    using QObject::QObject;

    void put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer);
    int revision() const { return m_revision; }

    QVariantMap page(const QList<MachineState *> &states, bool isSingle, const QString &range, double price, double now) const;

    QVariantMap load(const MachineState *state, const QString &range) const;

    static bool isValid(const QJsonObject &history);
    static double monthlyWh(const QJsonObject &history, double now);
    static double wattHours(const QJsonObject &bucket);

signals:
    void changed();

private:
    QVariantMap single(const QJsonObject &history, double price, double now) const;

    QHash<QString, QJsonObject> m_loaded;
    QHash<QString, AgentProblem> m_problems;
    int m_revision = 0;
};
