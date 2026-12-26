#include "dates.h"

#include <QLocale>

namespace {

QString text(const QDateTime &time, const QString &format)
{
    return QLocale::c().toString(time, format);
}

QDateTime local(double seconds)
{
    return QDateTime::fromMSecsSinceEpoch(qint64(seconds * 1000));
}

}

bool Dates::uses12Hours()
{
    return QLocale::system().timeFormat(QLocale::ShortFormat).contains(u'a', Qt::CaseInsensitive);
}

QString Dates::hour(const QDateTime &time)
{
    return text(time, uses12Hours() ? "h AP" : "HH:00");
}

QString Dates::minute(const QDateTime &time)
{
    return text(time, uses12Hours() ? "h:mm AP" : "HH:mm");
}

QString Dates::bar(double start, const QString &range)
{
    const QDateTime time = local(start);
    if (range == "day")
        return text(time, "ddd ") + hour(time);
    return text(time, range == "year" ? "MMMM yyyy" : "ddd, MMM d");
}

QString Dates::point(double start, const QString &range)
{
    const QDateTime time = local(start);
    if (range == "day")
        return text(time, "ddd ") + minute(time);
    return range == "year" ? text(time, "ddd, MMM d") : text(time, "MMM d, ") + hour(time);
}

QString Dates::reset(double at, double left)
{
    const QDateTime time = local(at);
    return text(time, left < 6 * 86400 ? "ddd " : "MMM d, ") + minute(time);
}

QString Dates::since(double at)
{
    const QDateTime time = local(at);
    return text(time, "MMM d, yyyy, ") + minute(time);
}
