#include "tokenusage.h"

#include "palette.h"
#include "units.h"

#include <QJsonArray>
#include <QMap>
#include <algorithm>
#include <array>

namespace {

constexpr std::array kinds{"cacheRead", "input", "cacheWrite", "output"};
constexpr std::array kindNames{"cached input", "new input", "cache writes", "output"};

using Counts = std::array<double, kinds.size()>;

QVariantList describe(const Counts &counts)
{
    QVariantList list;
    for (size_t i = 0; i < kinds.size(); ++i)
        list.append(QVariantMap{{"name", QLatin1String(kindNames[i])}, {"value", Units::tokens(counts[i])}});
    return list;
}

double sum(const QJsonObject &counts)
{
    double total = 0;
    for (const char *kind : kinds)
        total += counts[QLatin1String(kind)].toDouble();
    return total;
}

struct Provider {
    QString id;
    QString name;
    double total = 0;
    QHash<QString, double> models;
    QMap<double, HistoryTrack::Point> bars;
};

QString shareText(double part, double whole)
{
    const double share = whole > 0 ? part / whole * 100 : 0;
    return share > 0 && share < 0.5 ? QStringLiteral("<1%") : Units::percent(share).trimmed();
}

QVariantList topModels(const Provider &provider)
{
    QStringList names = provider.models.keys();
    std::ranges::sort(names, [&](const QString &a, const QString &b) {
        const double x = provider.models[a], y = provider.models[b];
        return x == y ? a < b : x > y;
    });
    QVariantList list;
    for (const QString &name : names.first(std::min<qsizetype>(names.size(), 3)))
        list.append(QVariantMap{{"name", name}, {"value", Units::tokens(provider.models[name])}});
    return list;
}

}

bool TokenStore::isValid(const QJsonObject &usage)
{
    return usage["providers"].isArray() && std::ranges::all_of(usage["providers"].toArray(), [](const QJsonValue &p) {
        return p["id"].isString() && p["name"].isString() && p["total"].isObject() && p["models"].isArray() && p["bars"].isArray()
            && std::ranges::all_of(p["bars"].toArray(), [](const QJsonValue &b) { return b["t"].isDouble() && b["end"].toDouble() > b["t"].toDouble(); });
    });
}

void TokenStore::put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer)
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
    emit changed();
}

bool TokenStore::isScanning(const QList<MachineState *> &states, const QString &range) const
{
    return std::ranges::any_of(states, [&](MachineState *state) { return m_loaded.value(state->id() + u' ' + range)["scanning"].toBool(); });
}

QVariantMap TokenStore::page(const QList<MachineState *> &states, const QString &range) const
{
    QList<Provider> providers;
    Counts counts{};
    QMap<double, Counts> bars;
    QStringList missing;
    double start = 0, end = 0, total = 0;
    bool isLoading = false;
    for (MachineState *state : states) {
        const QString key = state->id() + u' ' + range;
        if (const auto problem = m_problems.constFind(key); problem != m_problems.cend())
            missing.append(QStringLiteral("Tokens from %1 are not included. %2").arg(state->name(), problem->detail.isEmpty() ? problem->title() + u'.' : problem->detail));
        const auto usage = m_loaded.constFind(key);
        if (usage == m_loaded.cend()) {
            isLoading |= !m_problems.contains(key);
            continue;
        }
        if (const double from = (*usage)["start"].toDouble(); from > 0)
            start = start > 0 ? std::min(start, from) : from;
        end = std::max(end, (*usage)["end"].toDouble());
        for (const QJsonValue &item : (*usage)["providers"].toArray()) {
            const QString id = item["id"].toString();
            auto it = std::ranges::find(providers, id, &Provider::id);
            if (it == providers.end()) {
                providers.append({id, item["name"].toString(), 0, {}, {}});
                it = providers.end() - 1;
            }
            for (size_t i = 0; i < kinds.size(); ++i) {
                const double count = item["total"][QLatin1String(kinds[i])].toDouble();
                it->total += count;
                counts[i] += count;
                total += count;
            }
            for (const QJsonValue &model : item["models"].toArray())
                it->models[model["name"].toString()] += model["tokens"].toDouble();
            for (const QJsonValue &bar : item["bars"].toArray()) {
                const double at = bar["t"].toDouble();
                const double known = it->bars.contains(at) ? it->bars[at].value : 0;
                it->bars[at] = {at, bar["end"].toDouble(), known + sum(bar.toObject())};
                for (size_t i = 0; i < kinds.size(); ++i)
                    bars[at][i] += bar[QLatin1String(kinds[i])].toDouble();
            }
        }
    }
    providers.removeIf([](const Provider &p) { return p.total <= 0; });
    std::ranges::stable_sort(providers, {}, [](const Provider &p) { return Palette::providerRank(p.id); });

    QVariantList list, tracks;
    for (const Provider &provider : std::as_const(providers)) {
        const QVariantMap track = HistoryTrack{provider.id, provider.name, Palette::provider(provider.id), false, -1, provider.bars.values()}.toMap();
        tracks.append(track);
        list.append(QVariantMap{{"id", provider.id}, {"name", provider.name}, {"color", Palette::provider(provider.id)}, {"tokens", provider.total},
                                {"tokensText", Units::tokens(provider.total)}, {"share", shareText(provider.total, total)},
                                {"models", topModels(provider)}, {"track", track}});
    }
    QVariantMap barKinds;
    for (const auto &[start, kinds] : bars.asKeyValueRange())
        barKinds.insert(QString::number(qint64(start)), describe(kinds));
    return {{"providers", list}, {"tracks", tracks}, {"kinds", describe(counts)}, {"barKinds", barKinds}, {"totalText", Units::tokens(total)}, {"start", start}, {"end", end},
            {"isScanning", isScanning(states, range)}, {"isLoading", isLoading}, {"missing", missing}};
}
