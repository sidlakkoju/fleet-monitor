#include "units.h"

#include <QStringList>
#include <cmath>
#include <utility>

namespace {

std::pair<QString, QString> scaled(double value)
{
    if (!std::isfinite(value) || value <= 0)
        return {QStringLiteral("   0"), QStringLiteral("B")};
    static const QStringList units{"B", "KiB", "MiB", "GiB", "TiB", "PiB"};
    int unit = 0;
    while (value >= 999.5 && unit < units.size() - 1) {
        value /= 1024;
        ++unit;
    }
    const int digits = unit == 0 ? 0 : value < 9.995 ? 2 : value < 99.95 ? 1 : 0;
    return {Units::fixed(value, digits).rightJustified(4), units[unit]};
}

}

QString Units::fixed(double value, int digits)
{
    return QString::number(value, 'f', digits);
}

QString Units::percent(double value)
{
    if (!std::isfinite(value))
        return QStringLiteral("  –%");
    return (QString::number(std::llround(value)) + u'%').rightJustified(4);
}

QString Units::share(double value, double total)
{
    if (!std::isfinite(value) || !std::isfinite(total) || total <= 0)
        return QStringLiteral("–");
    const double percent = value / total * 100;
    return percent > 0 && percent < 0.5 ? QStringLiteral("<1%") : fixed(percent, 0) + u'%';
}

QString Units::bytes(double value)
{
    const auto [number, unit] = scaled(value);
    return number + u' ' + unit.leftJustified(3);
}

QString Units::rate(double value)
{
    const auto [number, unit] = scaled(value);
    return number + u' ' + (unit + "/s").leftJustified(5);
}

QString Units::load(double value)
{
    return fixed(value, value < 99.995 ? 2 : 1).rightJustified(5);
}

QString Units::frequency(double mhz)
{
    return mhz >= 1000 ? fixed(mhz / 1000, 2) + " GHz" : fixed(mhz, 0) + " MHz";
}

QString Units::celsius(double value)
{
    return (fixed(value, 0) + "°C").rightJustified(5);
}

QString Units::watts(double value)
{
    return fixed(value, std::abs(value) < 99.95 ? 1 : 0).rightJustified(4) + " W";
}

QString Units::energy(double wh)
{
    if (!std::isfinite(wh))
        return QStringLiteral("–");
    if (wh < 999.5)
        return fixed(wh, wh < 9.95 ? 1 : 0) + " Wh";
    const double kwh = wh / 1000;
    return fixed(kwh, kwh < 9.995 ? 2 : kwh < 99.95 ? 1 : 0) + " kWh";
}

QString Units::money(double dollars)
{
    if (!std::isfinite(dollars))
        return QStringLiteral("–");
    if (dollars > 0 && dollars < 0.005)
        return QStringLiteral("<$0.01");
    return u'$' + fixed(dollars, dollars < 999.5 ? 2 : 0);
}

QString Units::price(double dollars)
{
    QString text = fixed(dollars, 4);
    while (text.endsWith(u'0') && text.size() - text.indexOf(u'.') > 3)
        text.chop(1);
    return text;
}

double Units::parsePrice(const QString &text)
{
    bool ok = false;
    const double value = QString(text).replace(u',', u'.').trimmed().toDouble(&ok);
    return ok && std::isfinite(value) && value >= 0 && value <= 100 ? value : -1;
}

QString Units::processCPU(double value)
{
    return fixed(value, value < 999.95 ? 1 : 0).rightJustified(5);
}

QString Units::duration(double seconds)
{
    const qint64 minutes = qint64(std::max(seconds, 0.0)) / 60;
    const qint64 days = minutes / 1440, hours = minutes / 60 % 24, rest = minutes % 60;
    if (days > 0)
        return QStringLiteral("%1d %2h").arg(days).arg(hours);
    if (hours > 0)
        return QStringLiteral("%1h %2m").arg(hours).arg(rest);
    return QStringLiteral("%1m").arg(rest);
}

QString Units::ago(double seconds)
{
    return seconds < 60 ? QStringLiteral("%1s ago").arg(qint64(std::max(seconds, 0.0))) : duration(seconds) + " ago";
}

QString Units::tokens(double count)
{
    static const QStringList units{"", "K", "M", "B", "T"};
    int unit = 0;
    while (count >= 999.5 && unit < units.size() - 1) {
        count /= 1000;
        ++unit;
    }
    QString text = fixed(count, unit == 0 || count >= 99.95 ? 0 : count >= 9.995 ? 1 : 2);
    while (text.contains(u'.') && (text.endsWith(u'0') || text.endsWith(u'.')))
        text.chop(1);
    return text + units[unit];
}
