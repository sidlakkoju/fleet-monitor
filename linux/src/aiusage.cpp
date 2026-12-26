#include "aiusage.h"

#include "dates.h"
#include "palette.h"
#include "units.h"

#include <QJsonArray>
#include <QMap>
#include <algorithm>
#include <cmath>

namespace {

struct Copy {
    QString machine;
    QJsonObject usage;
    QJsonObject account;
};

QString joined(const QStringList &names)
{
    if (names.size() < 3)
        return names.join(" and ");
    return names.first(names.size() - 1).join(", ") + ", and " + names.last();
}

QString spendText(const QJsonObject &spend)
{
    const QString currency = spend["currency"].toString("USD");
    const auto amount = [&](double value) { return currency == "USD" ? Units::money(value) : Units::fixed(value, 2) + u' ' + currency; };
    const QString used = amount(spend["used"].toDouble());
    return spend["limit"].isDouble() ? used + " of " + amount(spend["limit"].toDouble()) : used;
}

QVariantMap describeWindow(const QJsonObject &window, double now)
{
    const double resetsAt = window["resetsAt"].toDouble(), left = resetsAt - now;
    const bool hasReset = resetsAt > 0 && left <= 0;
    QString text = "not started";
    if (hasReset)
        text = "has reset, not read since";
    else if (resetsAt > 0)
        text = "resets in " + Units::duration(left) + ", " + Dates::reset(resetsAt, left);
    const double used = std::clamp(window["used"].toDouble(), 0.0, 100.0), rest = 100 - used;
    const bool isUsedUp = std::llround(rest) <= 0;
    return {{"id", window["id"].toString()}, {"name", window["name"].toString()}, {"isPartial", window["partial"].toBool()}, {"isKnown", !hasReset},
            {"left", hasReset ? std::nan("") : rest}, {"color", Palette::ramp(used / 100)}, {"isUsedUp", !hasReset && isUsedUp},
            {"leftText", hasReset ? "–" : isUsedUp ? "used up" : Units::percent(rest).trimmed() + " left"}, {"resetText", text},
            {"resetsIn", resetsAt > 0 && !hasReset ? Units::duration(left) : QStringLiteral("–")}};
}

QVariantList tracks(const QList<Copy> &copies, const QString &provider, const QJsonArray &windows)
{
    QVariantList list;
    for (qsizetype i = 0; i < windows.size(); ++i) {
        const QString id = windows[i]["id"].toString();
        QMap<double, HistoryTrack::Point> points;
        for (const Copy &copy : copies) {
            const double step = copy.usage["step"].toDouble();
            if (step <= 0)
                continue;
            for (const QJsonValue &window : copy.account["windows"].toArray()) {
                if (window["id"].toString() != id)
                    continue;
                for (const QJsonValue &point : window["points"].toArray()) {
                    if (point.toArray().size() != 2)
                        continue;
                    const double start = point[0].toDouble(), left = 100 - std::clamp(point[1].toDouble(), 0.0, 100.0);
                    const double known = points.contains(start) ? points[start].value : 100;
                    points[start] = {start, start + step, std::min(known, left)};
                }
            }
        }
        if (points.isEmpty())
            continue;
        const HistoryTrack track{id, windows[i]["name"].toString(), Palette::window(provider, int(i)), false, points.last().value, points.values(), i > 1};
        list.append(track.toMap());
    }
    return list;
}

}

bool AIUsageStore::isValid(const QJsonObject &usage)
{
    return usage["accounts"].isArray() && std::ranges::all_of(usage["accounts"].toArray(), [](const QJsonValue &a) {
        return a["id"].isString() && a["provider"].isString() && a["name"].isString() && a["windows"].isArray()
            && std::ranges::all_of(a["windows"].toArray(), [](const QJsonValue &w) { return w["id"].isString() && w["name"].isString() && w["used"].isDouble(); });
    });
}

void AIUsageStore::put(const QString &machine, const QString &range, const std::expected<QJsonObject, AgentProblem> &answer)
{
    if (!answer) {
        m_problems[machine] = answer.error();
    } else if (!isValid(*answer)) {
        m_problems[machine] = AgentProblem::unreadable();
    } else {
        m_latest[machine] = *answer;
        if (!range.isEmpty())
            m_logged[machine + u' ' + range] = *answer;
        m_problems.remove(machine);
    }
    ++m_revision;
    emit changed();
}

QList<AIUsageStore::Answer> AIUsageStore::answers(const QList<MachineState *> &states, const QString &range) const
{
    QList<Answer> list;
    for (MachineState *state : states) {
        const auto &source = range.isEmpty() ? m_latest : m_logged;
        const auto it = source.constFind(range.isEmpty() ? state->id() : state->id() + u' ' + range);
        if (it != source.cend())
            list.append({state->name(), *it});
    }
    return list;
}

QString AIUsageStore::problemText(const QString &problem, const QString &provider, const QString &name)
{
    const QString tool = provider == "claude" ? "Claude Code" : provider == "codex" ? "Codex" : provider == "grok" ? "Grok Build" : name;
    if (problem == "login_expired")
        return QStringLiteral("The login has expired. %1 renews it the next time it runs.").arg(tool);
    if (problem == "refused")
        return QStringLiteral("%1 refused to answer. Signing in to %2 again may help.").arg(name, tool);
    if (problem == "rate_limited")
        return QStringLiteral("Asked too often. The agent will try again later.");
    if (problem == "unreachable")
        return QStringLiteral("The agent could not reach %1.").arg(name);
    if (problem == "keychain")
        return QStringLiteral("macOS did not let the agent read the login from the Keychain.");
    if (problem == "unreadable")
        return QStringLiteral("The answer was not understood. Update fleet-agent.");
    return QStringLiteral("The usage could not be read.");
}

QVariantList AIUsageStore::merge(const QList<Answer> &answers, double now)
{
    QStringList order;
    QHash<QString, QList<Copy>> found;
    for (const Answer &answer : answers) {
        for (const QJsonValue &account : answer.usage["accounts"].toArray()) {
            const QString id = account["id"].toString();
            if (!found.contains(id))
                order.append(id);
            found[id].append({answer.machine, answer.usage, account.toObject()});
        }
    }
    const auto rank = [&](const QString &id) { return Palette::providerRank(found[id][0].account["provider"].toString()); };
    std::ranges::stable_sort(order, [&](const QString &a, const QString &b) { return rank(a) < rank(b); });

    QVariantList merged;
    for (const QString &id : std::as_const(order)) {
        const QList<Copy> &copies = found[id];
        const QJsonObject newest
            = std::ranges::max_element(copies, {}, [](const Copy &copy) { return copy.account["readAt"].toDouble(); })->account;
        QStringList machines;
        for (const Copy &copy : copies)
            machines.append(copy.machine);
        const double readAt = newest["readAt"].toDouble();
        const bool isStale = now - readAt > freshFor;
        const QString name = newest["name"].toString(), problem = newest["problem"].toString();
        QVariantList windows, facts;
        for (const QJsonValue &window : newest["windows"].toArray())
            windows.append(describeWindow(window.toObject(), now));
        if (newest["credits"].isDouble())
            facts.append(QVariantMap{{"name", "credits left"}, {"value", Units::fixed(newest["credits"].toDouble(), 2)}});
        if (newest["spend"].isObject())
            facts.append(QVariantMap{{"name", "extra usage"}, {"value", spendText(newest["spend"].toObject())}});
        const QString provider = newest["provider"].toString();
        const QVariantList limits = tracks(copies, provider, newest["windows"].toArray());
        double start = 0;
        for (const QVariant &track : limits) {
            const double first = track.toMap()["points"].toList().first().toList().first().toDouble();
            start = start > 0 ? std::min(start, first) : first;
        }
        merged.append(QVariantMap{
            {"id", id},
            {"provider", provider},
            {"color", Palette::provider(provider)},
            {"start", start},
            {"name", name},
            {"plan", newest["plan"].toString()},
            {"machines", machines},
            {"isStale", isStale},
            {"problemText", problem.isEmpty() || !isStale ? QString() : problemText(problem, provider, name)},
            {"windows", windows},
            {"facts", facts},
            {"source", (readAt > 0 ? "read " + Units::ago(now - readAt) + " · from " : QStringLiteral("from ")) + joined(machines)},
            {"tracks", limits},
        });
    }
    return merged;
}

bool AIUsageStore::hasAccounts(const QList<MachineState *> &states) const
{
    return std::ranges::any_of(answers(states, {}), [](const Answer &answer) { return !answer.usage["accounts"].toArray().isEmpty(); });
}

QVariantList AIUsageStore::rows(const QList<MachineState *> &states, double now) const
{
    QVariantList rows;
    qsizetype width = 0, numberWidth = 4, resetWidth = 0;
    for (const QVariant &item : merge(answers(states, {}), now)) {
        const QVariantMap account = item.toMap();
        const QString name = account["name"].toString().toLower().section(u' ', 0, 0);
        for (const QVariant &entry : account["windows"].toList()) {
            const QVariantMap window = entry.toMap();
            if (window["isPartial"].toBool() && !(window["left"].toDouble() <= 20))
                continue;
            const QString label = name + u' ' + window["name"].toString().toLower(), reset = window["resetsIn"].toString();
            const double left = window["left"].toDouble();
            const QString number = window["isUsedUp"].toBool() ? QStringLiteral("used up") : Units::percent(left);
            width = std::max(width, label.size());
            numberWidth = std::max(numberWidth, number.size());
            resetWidth = std::max(resetWidth, reset.size());
            rows.append(QVariantMap{{"label", label}, {"percent", left}, {"color", window["color"]}, {"number", number},
                                    {"detail", reset}, {"isStale", account["isStale"]}});
        }
    }
    for (QVariant &item : rows) {
        QVariantMap row = item.toMap();
        row["label"] = row["label"].toString().leftJustified(width);
        row["number"] = row["number"].toString().rightJustified(numberWidth);
        row["detail"] = row["detail"].toString().rightJustified(resetWidth);
        item = row;
    }
    return rows;
}

QVariantMap AIUsageStore::page(const QList<MachineState *> &states, const QString &range, double now) const
{
    const QList<Answer> known = answers(states, range);
    const QVariantList accounts = merge(known, now);
    double start = 0, end = 0;
    for (const Answer &answer : known) {
        const double from = answer.usage["start"].toDouble(), to = answer.usage["end"].toDouble();
        if (from > 0)
            start = start > 0 ? std::min(start, from) : from;
        end = std::max(end, to);
    }
    QStringList missing;
    bool isLoaded = true;
    for (MachineState *state : states) {
        const auto problem = m_problems.constFind(state->id());
        if (problem != m_problems.cend())
            missing.append(accounts.isEmpty() ? state->name() + ": " + problem->title() + ". " + problem->text()
                                              : state->name() + " is not included. " + problem->title() + ".");
        else if (!m_logged.contains(state->id() + u' ' + range))
            isLoaded = false;
    }
    const bool allFailed = missing.size() == states.size() && !states.isEmpty();
    return {{"state", !accounts.isEmpty() ? "ready" : isLoaded ? "empty" : "loading"}, {"accounts", accounts}, {"start", start}, {"end", end},
            {"missing", accounts.isEmpty() && !allFailed ? QStringList() : missing}};
}
