#include "timeseries.h"

#include <algorithm>

void TimeSeries::append(double value, double time)
{
    if (!points.isEmpty()) {
        const double last = points.last().time;
        if (time < last - 2)
            points.clear();
        else if (time <= last)
            return;
    }
    points.append({time, value});
    const double cutoff = time - window - hold;
    points.erase(points.begin(), std::ranges::find_if(points, [&](const Point &p) { return p.time >= cutoff; }));
}

double TimeSeries::peak() const
{
    double top = 0;
    for (const Point &point : points)
        top = std::max(top, point.value);
    return top;
}

QList<std::optional<double>> TimeSeries::columns(int count) const
{
    QList<std::optional<double>> result(std::max(count, 0));
    if (count <= 0 || points.isEmpty())
        return result;
    const qint64 end = qint64(points.last().time);
    const Point *previous = nullptr;
    qint64 previousSlot = 0;
    for (const Point &point : points) {
        const qint64 slot = qint64(point.time) - end + count - 1;
        if (previous && point.time - previous->time <= hold) {
            for (qint64 gap = std::max<qint64>(previousSlot + 1, 0); gap < slot; ++gap)
                result[gap] = previous->value;
        }
        if (slot >= 0)
            result[slot] = std::max(result[slot].value_or(0), point.value);
        previous = &point;
        previousSlot = slot;
    }
    return result;
}

void LiveHistory::record(const Sample &sample)
{
    const auto add = [&](const QString &track, double value) { m_tracks[track].append(value, sample.time); };
    add("cpu", sample.number("cpu", "total"));
    add("memory", sample.number("mem", "usedPercent"));
    for (const char *key : {"diskRead", "diskWrite", "netDown", "netUp"})
        add(QLatin1String(key), sample.data[QLatin1String(key)].toDouble());
    if (const QVariant energy = sample.data.value("energy"); energy.isValid())
        add("watts", energy.toMap()["watts"].toDouble());
    const QVariantList gpus = sample.data["gpus"].toList();
    for (qsizetype i = 0; i < gpus.size(); ++i)
        add(QStringLiteral("gpu%1").arg(i), gpus[i].toMap()["util"].toDouble());
}
