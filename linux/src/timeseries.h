#pragma once

#include "sample.h"

#include <QHash>
#include <QList>
#include <QMetaType>
#include <optional>

class TimeSeries {
    Q_GADGET
    Q_PROPERTY(double latest READ latest)
    Q_PROPERTY(double peak READ peak)

public:
    static constexpr int window = 150;
    static constexpr double hold = 5;

    struct Point {
        double time;
        double value;
        bool operator==(const Point &) const = default;
    };

    void append(double value, double time);
    double latest() const { return points.isEmpty() ? 0 : points.last().value; }
    double peak() const;
    QList<std::optional<double>> columns(int count) const;
    bool operator==(const TimeSeries &) const = default;

    QList<Point> points;
};

class LiveHistory {
public:
    TimeSeries operator[](const QString &track) const { return m_tracks.value(track); }
    void record(const Sample &sample);

private:
    QHash<QString, TimeSeries> m_tracks;
};
