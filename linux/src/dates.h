#pragma once

#include <QDateTime>
#include <QString>

namespace Dates {

bool uses12Hours();
QString hour(const QDateTime &time);
QString minute(const QDateTime &time);
QString bar(double start, const QString &range);
QString point(double start, const QString &range);
QString reset(double at, double left);
QString since(double at);

}
