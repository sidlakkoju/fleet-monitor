#pragma once

#include <QHash>
#include <QString>
#include <QVariantList>

class ProcessOrder {
public:
    static constexpr double hold = 3;

    void update(const QVariantList &latest, const QString &key, double now);
    const QVariantList &rows() const { return m_rows; }
    QVariantList filtered(const QString &text) const;

private:
    QVariantList m_rows;
    QString m_key;
    QHash<int, double> m_averages;
    double m_sortedAt = 0;
    bool m_isSorted = false;
};
