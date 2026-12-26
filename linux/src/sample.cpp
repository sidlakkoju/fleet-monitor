#include "sample.h"

#include "units.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <algorithm>

namespace {

double share(double part, double whole)
{
    return whole > 0 ? std::clamp(part / whole * 100, 0.0, 100.0) : 0;
}

bool hasNumbers(const QJsonObject &o, std::initializer_list<const char *> keys)
{
    return std::ranges::all_of(keys, [&](const char *key) { return o[QLatin1String(key)].isDouble(); });
}

bool hasStrings(const QJsonObject &o, std::initializer_list<const char *> keys)
{
    return std::ranges::all_of(keys, [&](const char *key) { return o[QLatin1String(key)].isString(); });
}

template<typename Check>
bool isList(const QJsonValue &value, Check check)
{
    if (value.isUndefined() || value.isNull())
        return true;
    return value.isArray() && std::ranges::all_of(value.toArray(), [&](const QJsonValue &item) { return check(item.toObject()); });
}

bool isComplete(const QJsonObject &s)
{
    const QJsonObject cpu = s["cpu"].toObject(), battery = s["battery"].toObject(), procs = s["procs"].toObject();
    const QJsonArray cores = cpu["cores"].toArray();
    return s["ts"].isDouble() && hasStrings(s["host"].toObject(), {"name"}) && hasNumbers(cpu, {"total"}) && cpu["cores"].isArray()
        && cpu["load"].isArray() && std::ranges::all_of(cores, [](const QJsonValue &core) { return core.isDouble(); })
        && hasNumbers(s["mem"].toObject(), {"total", "used", "available", "cached", "swapTotal", "swapUsed"})
        && isList(s["disks"], [](const QJsonObject &o) { return hasStrings(o, {"mount", "device", "fs"}) && hasNumbers(o, {"total", "used", "free"}); })
        && isList(s["diskIO"], [](const QJsonObject &o) { return hasStrings(o, {"device"}) && hasNumbers(o, {"read", "write"}); })
        && isList(s["net"], [](const QJsonObject &o) { return hasStrings(o, {"name"}) && hasNumbers(o, {"rx", "tx", "rxTotal", "txTotal"}); })
        && (!s["battery"].isObject() || (hasNumbers(battery, {"percent"}) && hasStrings(battery, {"state"})))
        && (!s["energy"].isObject() || hasNumbers(s["energy"].toObject(), {"watts", "todayWh"}))
        && isList(s["gpus"], [](const QJsonObject &o) { return hasStrings(o, {"name"}) && hasNumbers(o, {"util"}); })
        && isList(s["temps"], [](const QJsonObject &o) { return hasStrings(o, {"label"}) && hasNumbers(o, {"c"}); })
        && isList(s["fans"], [](const QJsonObject &o) { return hasStrings(o, {"label"}) && hasNumbers(o, {"rpm"}); })
        && (!s["procs"].isObject()
            || (hasNumbers(procs, {"total"})
                && isList(procs["top"], [](const QJsonObject &o) { return hasNumbers(o, {"pid", "cpu", "mem"}) && hasStrings(o, {"name", "user"}); })));
}

double sum(const QVariantList &list, const QString &key)
{
    double total = 0;
    for (const QVariant &item : list)
        total += item.toMap()[key].toDouble();
    return total;
}

}

AgentProblem checkVersion(const QJsonObject &json)
{
    if (json["v"].isDouble() && json["v"].toInt() != Sample::supportedVersion)
        return AgentProblem::agent(QStringLiteral("It speaks protocol %1; this app needs %2.").arg(json["v"].toInt()).arg(Sample::supportedVersion));
    return {};
}

std::expected<QJsonObject, AgentProblem> decodeReply(const QByteArray &json)
{
    const QJsonDocument doc = QJsonDocument::fromJson(json);
    if (!doc.isObject())
        return std::unexpected(AgentProblem::unreadable());
    if (const AgentProblem problem = checkVersion(doc.object()))
        return std::unexpected(problem);
    return doc.object();
}

std::expected<Sample, AgentProblem> Sample::decode(const QByteArray &json)
{
    return decodeReply(json).and_then([](const QJsonObject &object) { return decode(object); });
}

std::expected<Sample, AgentProblem> Sample::decode(const QJsonObject &json)
{
    if (const AgentProblem problem = checkVersion(json))
        return std::unexpected(problem);
    if (!json["v"].isDouble() || !isComplete(json))
        return std::unexpected(AgentProblem::unreadable());

    Sample sample{json["ts"].toDouble() / 1000, json["detail"].toBool(), json.toVariantMap()};
    QVariantMap &data = sample.data;
    for (const char *key : {"disks", "diskIO", "net", "gpus", "temps", "fans"})
        data.insert(QLatin1String(key), data.value(QLatin1String(key)).toList());

    QVariantMap mem = data["mem"].toMap();
    mem["usedPercent"] = share(mem["used"].toDouble(), mem["total"].toDouble());
    mem["swapPercent"] = share(mem["swapUsed"].toDouble(), mem["swapTotal"].toDouble());
    data["mem"] = mem;

    QVariantList disks;
    QVariantMap mainDisk;
    for (const QVariant &item : data["disks"].toList()) {
        QVariantMap disk = item.toMap();
        const double total = disk["total"].toDouble();
        disk["usedPercent"] = share(total - disk["free"].toDouble(), total);
        disks.append(disk);
        const bool isRoot = disk["mount"] == "/", hasRoot = mainDisk["mount"] == "/";
        if (isRoot || (!hasRoot && total > mainDisk["total"].toDouble()))
            mainDisk = disk;
    }
    data["disks"] = disks;
    if (!mainDisk.isEmpty())
        data["mainDisk"] = mainDisk;

    QVariantList physical, virtuals;
    for (const QVariant &item : data["net"].toList())
        (item.toMap()["virtual"].toBool() ? virtuals : physical).append(item);
    std::ranges::stable_sort(physical, [](const QVariant &a, const QVariant &b) {
        const QVariantMap x = a.toMap(), y = b.toMap();
        const double p = x["rxTotal"].toDouble() + x["txTotal"].toDouble(), q = y["rxTotal"].toDouble() + y["txTotal"].toDouble();
        return p == q ? x["name"].toString() < y["name"].toString() : p > q;
    });
    data["physicalNet"] = physical;
    data["virtualNet"] = virtuals;
    data["netDown"] = sum(physical, "rx");
    data["netUp"] = sum(physical, "tx");
    data["diskRead"] = sum(data["diskIO"].toList(), "read");
    data["diskWrite"] = sum(data["diskIO"].toList(), "write");
    data["warnings"] = sampleWarnings(data);
    return sample;
}

double Sample::number(const char *section, const char *key) const
{
    return data[QLatin1String(section)].toMap()[QLatin1String(key)].toDouble();
}

QVariantList sampleWarnings(const QVariantMap &sample)
{
    struct Warning {
        bool isCritical;
        QString text;
    };
    QList<Warning> found;

    const QVariantMap cpu = sample["cpu"].toMap(), mem = sample["mem"].toMap(), battery = sample["battery"].toMap();
    const QVariantList loads = cpu["load"].toList();
    const auto cores = cpu["cores"].toList().size();
    if (!loads.isEmpty() && cores > 0) {
        const double load = loads.first().toDouble(), perCore = load / double(cores);
        if (perCore >= 1.25)
            found.append({perCore >= 2, QStringLiteral("High load: %1 on %2 cores").arg(Units::load(load).trimmed()).arg(cores)});
    }

    if (const double total = mem["total"].toDouble(); total > 0) {
        const double available = mem["available"].toDouble();
        if (available / total < 0.10)
            found.append({available / total < 0.05, QStringLiteral("Low memory: %1 available").arg(Units::bytes(available).trimmed())});
    }

    for (const QVariant &item : sample["disks"].toList()) {
        const QVariantMap disk = item.toMap();
        const double total = disk["total"].toDouble(), free = disk["free"].toDouble();
        if (total > 0 && free / total < 0.10 && free < 100 * Units::gib)
            found.append({free / total < 0.05 && free < 25 * Units::gib,
                          QStringLiteral("Disk nearly full: %1, %2 free").arg(disk["mount"].toString(), Units::bytes(free).trimmed())});
    }

    if (const double percent = battery["percent"].toDouble(); battery["state"] == "discharging" && percent <= 20)
        found.append({percent <= 10, QStringLiteral("Low battery: %1").arg(Units::percent(percent).trimmed())});

    std::ranges::stable_sort(found, [](const Warning &a, const Warning &b) { return a.isCritical > b.isCritical; });
    QVariantList list;
    for (const Warning &warning : found)
        list.append(QVariantMap{{"isCritical", warning.isCritical}, {"text", warning.text}});
    return list;
}
