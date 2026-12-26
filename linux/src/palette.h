#pragma once

#include <QColor>
#include <QObject>

class Palette : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

    Q_INVOKABLE static QColor ramp(double position);
    Q_INVOKABLE static QColor part(const QString &id);
    Q_INVOKABLE static QColor machine(int index);
    Q_INVOKABLE static QColor provider(const QString &id);
    static QColor window(const QString &provider, int index);
    static int providerRank(const QString &id);

    static QColor dim() { return QColor::fromRgbF(0.61f, 0.65f, 0.70f); }
    static QColor unlit() { return QColor::fromRgbF(1, 1, 1, 0.09f); }
    static QColor background() { return QColor(0x0A, 0x0C, 0x0F); }
};
