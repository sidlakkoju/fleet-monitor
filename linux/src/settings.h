#pragma once

#include <QFontDatabase>
#include <QFontInfo>
#include <QGuiApplication>
#include <QObject>
#include <QSettings>
#include <algorithm>

class AppSettings : public QObject {
    Q_OBJECT
    Q_PROPERTY(double price READ price WRITE setPrice NOTIFY changed)
    Q_PROPERTY(double usualPrice READ usualPrice CONSTANT)
    Q_PROPERTY(QString energyRange READ energyRange WRITE setEnergyRange NOTIFY changed)
    Q_PROPERTY(bool energyShowsShares READ energyShowsShares WRITE setEnergyShowsShares NOTIFY changed)
    Q_PROPERTY(bool powerShowsShares READ powerShowsShares WRITE setPowerShowsShares NOTIFY changed)
    Q_PROPERTY(QString loadRange READ loadRange WRITE setLoadRange NOTIFY changed)
    Q_PROPERTY(QString aiRange READ aiRange WRITE setAIRange NOTIFY changed)
    Q_PROPERTY(QString monoFamily READ monoFamily CONSTANT)
    Q_PROPERTY(double textScale READ textScale CONSTANT)
    Q_PROPERTY(bool showsTray READ showsTray WRITE setShowsTray NOTIFY changed)

public:
    explicit AppSettings(QObject *parent = nullptr) : QObject(parent) {}

    static QString monoFamily() { return QFontDatabase::systemFont(QFontDatabase::FixedFont).family(); }
    static double textScale() { return std::clamp(QFontInfo(QGuiApplication::font()).pixelSize() / 13.0, 0.9, 1.6); }
    static double usualPrice() { return 0.30; }
    double price() const { return m_store.value("electricityPrice", usualPrice()).toDouble(); }
    QString energyRange() const { return choice("energyRange", {"day", "week", "month", "year"}, "day"); }
    bool energyShowsShares() const { return m_store.value("energyShowsShares", false).toBool(); }
    bool powerShowsShares() const { return m_store.value("powerShowsShares", false).toBool(); }
    QString loadRange() const { return choice("loadRange", {"day", "week", "month", "year"}, "day"); }
    QString aiRange() const { return choice("aiUsageRange", {"day", "week", "month"}, "week"); }
    bool hasSeenSetup() const { return m_store.value("hasSeenSetup", false).toBool(); }
    bool showsTray() const { return m_store.value("showsTray", true).toBool(); }

    void setPrice(double price) { set("electricityPrice", price); }
    void setEnergyRange(const QString &range) { set("energyRange", range); }
    void setEnergyShowsShares(bool shows) { set("energyShowsShares", shows); }
    void setPowerShowsShares(bool shows) { set("powerShowsShares", shows); }
    void setLoadRange(const QString &range) { set("loadRange", range); }
    void setAIRange(const QString &range) { set("aiUsageRange", range); }
    void setHasSeenSetup(bool seen) { set("hasSeenSetup", seen); }
    void setShowsTray(bool shows) { set("showsTray", shows); }

    Q_INVOKABLE QVariant window(const QString &key, const QVariant &usual) const { return m_store.value("window/" + key, usual); }
    Q_INVOKABLE void setWindow(const QString &key, const QVariant &value) { m_store.setValue("window/" + key, value); }

signals:
    void changed();

private:
    QString choice(const QString &key, const QStringList &allowed, const QString &usual) const
    {
        const QString value = m_store.value(key, usual).toString();
        return allowed.contains(value) ? value : usual;
    }
    void set(const QString &key, const QVariant &value)
    {
        if (m_store.value(key) == value)
            return;
        m_store.setValue(key, value);
        emit changed();
    }

    QSettings m_store;
};
