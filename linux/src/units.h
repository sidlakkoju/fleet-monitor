#pragma once

#include <QObject>
#include <QString>

class Units : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

    static constexpr double kib = 1024.0;
    static constexpr double gib = 1024.0 * 1024 * 1024;

    Q_INVOKABLE static QString fixed(double value, int digits);
    Q_INVOKABLE static QString percent(double value);
    Q_INVOKABLE static QString bytes(double value);
    Q_INVOKABLE static QString rate(double value);
    Q_INVOKABLE static QString load(double value);
    Q_INVOKABLE static QString frequency(double mhz);
    Q_INVOKABLE static QString celsius(double value);
    Q_INVOKABLE static QString watts(double value);
    Q_INVOKABLE static QString energy(double wh);
    Q_INVOKABLE static QString money(double dollars);
    Q_INVOKABLE static QString share(double value, double total);
    Q_INVOKABLE static QString tokens(double count);
    Q_INVOKABLE static QString price(double dollars);
    Q_INVOKABLE static double parsePrice(const QString &text);
    Q_INVOKABLE static QString processCPU(double value);
    Q_INVOKABLE static QString duration(double seconds);
    Q_INVOKABLE static QString ago(double seconds);
};
