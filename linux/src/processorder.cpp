#include "processorder.h"

#include <QSet>
#include <algorithm>

namespace {

int pid(const QVariant &process) { return process.toMap()["pid"].toInt(); }

}

void ProcessOrder::update(const QVariantList &latest, const QString &key, double now)
{
    QHash<int, QVariant> byPID;
    QHash<int, double> averages, ranks;
    for (const QVariant &item : latest) {
        const QVariantMap process = item.toMap();
        const int id = process["pid"].toInt();
        if (byPID.contains(id))
            continue;
        byPID.insert(id, item);
        const double cpu = process["cpu"].toDouble();
        const double average = m_averages.contains(id) ? m_averages[id] + (cpu - m_averages[id]) * 0.4 : cpu;
        averages.insert(id, average);
        ranks.insert(id, key == "cpu" ? average : process["mem"].toDouble());
    }
    m_averages = averages;

    if (!m_isSorted || key != m_key || now - m_sortedAt >= hold || now < m_sortedAt) {
        m_rows = byPID.values();
        std::ranges::sort(m_rows, [&](const QVariant &a, const QVariant &b) {
            const int x = pid(a), y = pid(b);
            return ranks[x] == ranks[y] ? x < y : ranks[x] > ranks[y];
        });
        m_key = key;
        m_sortedAt = now;
        m_isSorted = true;
        return;
    }

    QVariantList rows, added;
    QSet<int> shown;
    for (const QVariant &row : std::as_const(m_rows)) {
        shown.insert(pid(row));
        if (const auto it = byPID.constFind(pid(row)); it != byPID.cend())
            rows.append(*it);
    }
    for (const QVariant &item : latest) {
        if (!shown.contains(pid(item)))
            added.append(item);
    }
    std::ranges::sort(added, [](const QVariant &a, const QVariant &b) { return a.toMap()["cpu"].toDouble() > b.toMap()["cpu"].toDouble(); });
    m_rows = rows + added;
}

QVariantList ProcessOrder::filtered(const QString &text) const
{
    const QString needle = text.trimmed();
    if (needle.isEmpty())
        return m_rows;
    QVariantList rows;
    std::ranges::copy_if(m_rows, std::back_inserter(rows),
                         [&](const QVariant &row) { return row.toMap()["name"].toString().contains(needle, Qt::CaseInsensitive); });
    return rows;
}
