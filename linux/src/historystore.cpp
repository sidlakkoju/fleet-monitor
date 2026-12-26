#include "historystore.h"

#include "dates.h"
#include "palette.h"
#include "units.h"

#include <QJsonArray>
#include <algorithm>
#include <functional>
#include <optional>

namespace {

using Value = std::function<std::optional<double>(const QJsonObject &)>;

QList<HistoryTrack::Point> points(const QJsonArray &buckets, const Value &value)
{
    QList<HistoryTrack::Point> list;
    for (const QJsonValue &item : buckets) {
        const QJsonObject bucket = item.toObject();
        if (const auto v = value(bucket))
            list.append({bucket["t"].toDouble(), bucket["end"].toDouble(), *v});
    }
    return list;
}

Value field(const QString &key)
{
    return [key](const QJsonObject &b) -> std::optional<double> {
        return b[key].isDouble() ? std::optional(b[key].toDouble()) : std::nullopt;
    };
}

std::optional<double> watts(const QJsonObject &bucket)
{
    return bucket["power"].isObject() ? std::optional(bucket["power"]["watts"].toDouble()) : std::nullopt;
}

QVariantMap fact(const QString &name, const QString &value)
{
    return {{"name", name}, {"value", value}};
}

QString caption(const QString &range)
{
    return range == "day" ? "last 24 hours" : range == "week" ? "last 7 days" : range == "month" ? "last 30 days" : "last 12 months";
}

QVariantList maps(const QList<HistoryTrack> &tracks)
{
    QVariantList list;
    for (const HistoryTrack &track : tracks) {
        if (!track.points.isEmpty())
            list.append(track.toMap());
    }
    return list;
}

QString powerText(const QString &power)
{
    return power == "battery" ? "on battery" : power == "charging" ? "charging" : power == "ac" ? "plugged in" : QString();
}

}

double HistoryTrack::sum() const
{
    double total = 0;
    for (const Point &point : points)
        total += point.value;
    return total;
}

QList<QList<HistoryTrack::Point>> HistoryTrack::runs() const
{
    QList<QList<Point>> list;
    for (const Point &point : points) {
        if (list.isEmpty() || list.last().last().end != point.start)
            list.append(QList<Point>());
        list.last().append(point);
    }
    return list;
}

const HistoryTrack::Point *HistoryTrack::at(double time) const
{
    const auto it = std::ranges::find_if(points, [&](const Point &p) { return p.start <= time && time < p.end; });
    return it == points.end() ? nullptr : &*it;
}

QVariantMap HistoryTrack::toMap() const
{
    QVariantList list;
    for (const Point &point : points)
        list.append(QVariant(QVariantList{point.start, point.end, point.value}));
    return {{"id", id}, {"name", name}, {"color", color}, {"isEstimate", isEstimate}, {"average", average}, {"sum", sum()}, {"points", list},
            {"isDashed", isDashed}};
}

HistoryTrack HistoryTrack::fromMap(const QVariantMap &map)
{
    HistoryTrack track{map["id"].toString(), map["name"].toString(), map["color"].value<QColor>(), map["isEstimate"].toBool(), map["average"].toDouble(), {},
                       map["isDashed"].toBool()};
    for (const QVariant &item : map["points"].toList()) {
        const QVariantList point = item.toList();
        if (point.size() == 3)
            track.points.append({point[0].toDouble(), point[1].toDouble(), point[2].toDouble()});
    }
    return track;
}

bool HistoryStore::isValid(const QJsonObject &history)
{
    const auto isBucket = [](const QJsonValue &item) {
        const QJsonObject b = item.toObject();
        for (const char *key : {"t", "end", "secs", "cpu", "cpuMax", "mem"}) {
            if (!b[QLatin1String(key)].isDouble())
                return false;
        }
        const QJsonObject power = b["power"].toObject();
        return !b["power"].isObject() || (power["watts"].isDouble() && power["peak"].isDouble() && power["wh"].isObject());
    };
    return history["start"].isDouble() && history["end"].isDouble() && history["parts"].isArray() && history["series"].isArray()
        && history["bars"].isArray() && std::ranges::all_of(history["series"].toArray(), isBucket)
        && std::ranges::all_of(history["bars"].toArray(), isBucket) && (!history["total"].isObject() || isBucket(history["total"]));
}

double HistoryStore::wattHours(const QJsonObject &bucket)
{
    double total = 0;
    for (const QJsonValue &part : bucket["power"]["wh"].toObject())
        total += part.toDouble();
    return total;
}

double HistoryStore::monthlyWh(const QJsonObject &history, double now)
{
    const QJsonObject total = history["total"].toObject();
    if (!history["since"].isDouble() || !total["power"].isObject())
        return -1;
    const double hours = (std::min(now, history["end"].toDouble()) - std::max(history["start"].toDouble(), history["since"].toDouble())) / 3600;
    return hours >= 1 ? wattHours(total) / hours * 730.5 : -1;
}

void HistoryStore::put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer)
{
    const QString key = machine + u' ' + range;
    if (!answer) {
        m_problems[key] = answer.error();
    } else if (!isValid(*answer)) {
        m_problems[key] = AgentProblem::unreadable();
    } else {
        m_loaded[key] = *answer;
        m_problems.remove(key);
    }
    ++m_revision;
    emit changed();
}

QVariantMap HistoryStore::page(const QList<MachineState *> &states, bool isSingle, const QString &range, double price, double now) const
{
    struct Entry {
        MachineState *state;
        QColor color;
        QJsonObject history;
    };
    QList<Entry> entries;
    QVariantList problems;
    for (qsizetype i = 0; i < states.size(); ++i) {
        MachineState *state = states[i];
        const QString key = state->id() + u' ' + range;
        const bool isLoaded = m_loaded.contains(key);
        if (isLoaded)
            entries.append({state, Palette::machine(int(i)), m_loaded[key]});
        if (const auto problem = m_problems.constFind(key); problem != m_problems.cend())
            problems.append(QString((isSingle ? QString() : state->name() + ": ") + problem->title() + ". " + problem->text()
                                    + (isLoaded       ? " Showing what was loaded before."
                                           : isSingle ? ""
                                                      : " It is missing from the totals.")));
    }

    QVariantMap page{{"problems", problems}, {"caption", caption(range)}, {"isSingle", isSingle}};
    if (entries.isEmpty()) {
        page["state"] = problems.isEmpty() ? "loading" : "failed";
        return page;
    }
    if (std::ranges::all_of(entries, [](const Entry &e) { return !e.history["total"].isObject(); })) {
        page["state"] = "empty";
        page["needsAgent"] = std::ranges::all_of(entries, [](const Entry &e) { return e.state->isLocal(); });
        return page;
    }
    page["state"] = "ready";
    if (isSingle) {
        page.insert(single(entries[0].history, price, now));
        return page;
    }

    QList<HistoryTrack> energy, power;
    QVariantList facts, links;
    double wh = 0, nowWatts = 0, monthly = 0, since = 0;
    bool hasPower = false, hasNow = false, hasMonthly = false;
    page["start"] = entries[0].history["start"].toDouble();
    page["end"] = entries[0].history["end"].toDouble();
    for (const Entry &entry : entries) {
        const QJsonObject &history = entry.history;
        const QJsonObject total = history["total"].toObject();
        const QString id = entry.state->id(), name = entry.state->name();
        QString detail = total.isEmpty() ? "nothing logged" : "no power readings";
        if (total["power"].isObject()) {
            if (!hasPower) {
                page["start"] = history["start"].toDouble();
                page["end"] = history["end"].toDouble();
            }
            hasPower = true;
            wh += wattHours(total);
            detail = Units::energy(wattHours(total)) + " · " + Units::money(wattHours(total) / 1000 * price);
            energy.append({id, name, entry.color, false, -1, points(history["bars"].toArray(), [](const QJsonObject &b) {
                               return b["power"].isObject() ? std::optional(wattHours(b)) : std::nullopt;
                           })});
            power.append({id, name, entry.color, false, total["power"]["watts"].toDouble(), points(history["series"].toArray(), watts)});
        }
        links.append(QVariantMap{{"id", id}, {"name", name}, {"detail", detail}});
        if (history["now"].isObject()) {
            hasNow = true;
            nowWatts += history["now"]["watts"].toDouble();
        }
        if (const double month = monthlyWh(history, now); month >= 0) {
            hasMonthly = true;
            monthly += month;
        }
        if (const double first = history["since"].toDouble(); first > 0)
            since = since > 0 ? std::min(since, first) : first;
    }
    if (hasNow)
        facts.append(fact("now", Units::watts(nowWatts).trimmed()));
    if (hasMonthly)
        facts.append(fact("per month", Units::money(monthly / 1000 * price)));
    facts.append(fact("devices", QStringLiteral("%1 of %2").arg(entries.size()).arg(states.size())));
    page["hasPower"] = hasPower;
    page["wh"] = wh;
    page["facts"] = facts;
    page["energy"] = maps(energy);
    page["power"] = maps(power);
    page["links"] = links;
    if (since > 0)
        page["since"] = Dates::since(since);
    return page;
}

QVariantMap HistoryStore::single(const QJsonObject &history, double price, double now) const
{
    const QJsonObject total = history["total"].toObject(), power = total["power"].toObject(), battery = total["battery"].toObject();
    const QJsonArray series = history["series"].toArray(), bars = history["bars"].toArray(), parts = history["parts"].toArray();
    const bool hasPower = total["power"].isObject();
    QVariantMap page{{"start", history["start"].toDouble()}, {"end", history["end"].toDouble()}, {"hasPower", hasPower}, {"wh", wattHours(total)}};

    QVariantList facts;
    if (history["now"].isObject())
        facts.append(fact("now", Units::watts(history["now"]["watts"].toDouble()).trimmed()));
    if (hasPower) {
        facts.append(fact("average", Units::watts(power["watts"].toDouble()).trimmed()));
        facts.append(fact("peak", Units::watts(power["peak"].toDouble()).trimmed()));
    }
    if (const double monthly = monthlyWh(history, now); monthly >= 0)
        facts.append(fact("per month", Units::money(monthly / 1000 * price)));
    if (const QString state = powerText(history["now"]["power"].toString()); !state.isEmpty())
        facts.append(fact("power", state));
    page["facts"] = facts;

    if (hasPower) {
        QList<HistoryTrack> energy;
        for (const QJsonValue &item : parts) {
            const QString id = item["id"].toString();
            energy.append({id, item["name"].toString(), Palette::part(id), !item["measured"].toBool(), -1,
                           points(bars, [id](const QJsonObject &b) -> std::optional<double> {
                               const QJsonValue wh = b["power"]["wh"][id];
                               return wh.isDouble() ? std::optional(wh.toDouble()) : std::nullopt;
                           })});
        }
        page["energy"] = maps(energy);
        page["power"] = maps({{"power", "Power", Palette::part("system"), false, power["watts"].toDouble(), points(series, watts)}});
        page["parts"] = parts.toVariantList();
    }
    if (total["battery"].isObject())
        page["battery"] = QVariantList{fact("on battery", Units::duration(battery["secs"].toDouble())),
                                       fact("energy", Units::energy(battery["wh"].toDouble())),
                                       fact("charging", Units::duration(battery["chargeSecs"].toDouble())),
                                       fact("awake", Units::duration(total["secs"].toDouble()))};
    if (const double since = history["since"].toDouble(); since > 0)
        page["since"] = Dates::since(since);
    return page;
}

QVariantMap HistoryStore::load(const MachineState *state, const QString &range) const
{
    const QString key = state->id() + u' ' + range;
    const auto problem = m_problems.constFind(key);
    const auto found = m_loaded.constFind(key);
    QVariantMap page{{"problem", problem == m_problems.cend() ? QString() : problem->title() + ". " + problem->text()}};
    if (found == m_loaded.cend()) {
        page["state"] = problem == m_problems.cend() ? "loading" : "failed";
        return page;
    }
    const QJsonObject total = (*found)["total"].toObject();
    const QJsonArray series = (*found)["series"].toArray();
    page["state"] = total.isEmpty() ? "empty" : "ready";
    page["start"] = (*found)["start"].toDouble();
    page["end"] = (*found)["end"].toDouble();
    page["tracks"] = maps({{"cpu", "CPU", Palette::part("cpu"), false, total["cpu"].toDouble(-1), points(series, field("cpu"))},
                           {"gpu", "GPU", Palette::part("gpu"), false, total["gpu"].toDouble(-1), points(series, field("gpu"))},
                           {"memory", "Memory", Palette::part("memory"), false, total["mem"].toDouble(-1), points(series, field("mem"))}});
    return page;
}
