#pragma once

#include "historystore.h"
#include "timeseries.h"

#include <QColor>
#include <QQuickPaintedItem>

class DotGraph : public QQuickPaintedItem {
    Q_OBJECT
    Q_PROPERTY(TimeSeries series READ series WRITE setSeries NOTIFY changed)
    Q_PROPERTY(double ceiling READ ceiling WRITE setCeiling NOTIFY changed)
    Q_PROPERTY(QColor accent READ accent WRITE setAccent NOTIFY changed)
    Q_PROPERTY(bool usesRamp READ usesRamp WRITE setUsesRamp NOTIFY changed)
    Q_PROPERTY(bool hangsDown READ hangsDown WRITE setHangsDown NOTIFY changed)

public:
    explicit DotGraph(QQuickItem *parent = nullptr) : QQuickPaintedItem(parent) {}

    void paint(QPainter *painter) override;

    TimeSeries series() const { return m_series; }
    double ceiling() const { return m_ceiling; }
    QColor accent() const { return m_accent; }
    bool usesRamp() const { return m_usesRamp; }
    bool hangsDown() const { return m_hangsDown; }
    void setSeries(const TimeSeries &series) { set(m_series, series); }
    void setCeiling(double ceiling) { set(m_ceiling, ceiling); }
    void setAccent(const QColor &accent) { set(m_accent, accent); }
    void setUsesRamp(bool uses) { set(m_usesRamp, uses); }
    void setHangsDown(bool hangs) { set(m_hangsDown, hangs); }

    Q_INVOKABLE static double ceilingFor(double peak);

signals:
    void changed();

private:
    template<typename T>
    void set(T &member, const T &value)
    {
        if (member == value)
            return;
        member = value;
        emit changed();
        update();
    }

    TimeSeries m_series;
    double m_ceiling = 100;
    QColor m_accent;
    bool m_usesRamp = true;
    bool m_hangsDown = false;
};

class BlockMeter : public QQuickPaintedItem {
    Q_OBJECT
    Q_PROPERTY(double percent READ percent WRITE setPercent NOTIFY changed)
    Q_PROPERTY(QColor accent READ accent WRITE setAccent NOTIFY changed)

public:
    explicit BlockMeter(QQuickItem *parent = nullptr) : QQuickPaintedItem(parent) { setAntialiasing(true); }

    void paint(QPainter *painter) override;

    double percent() const { return m_percent; }
    QColor accent() const { return m_accent; }
    void setPercent(double percent);
    void setAccent(const QColor &accent);

signals:
    void changed();

private:
    double m_percent = 0;
    QColor m_accent = Qt::transparent;
};

class HistoryChart : public QQuickPaintedItem {
    Q_OBJECT
    Q_PROPERTY(QVariantList tracks READ tracks WRITE setTracks NOTIFY changed)
    Q_PROPERTY(bool isBars MEMBER m_isBars NOTIFY changed)
    Q_PROPERTY(QString quantity MEMBER m_quantity NOTIFY changed)
    Q_PROPERTY(bool fills MEMBER m_fills NOTIFY changed)
    Q_PROPERTY(QString range MEMBER m_range NOTIFY changed)
    Q_PROPERTY(double start MEMBER m_start NOTIFY changed)
    Q_PROPERTY(double end MEMBER m_end NOTIFY changed)
    Q_PROPERTY(double ceiling MEMBER m_ceiling NOTIFY changed)
    Q_PROPERTY(double textSize MEMBER m_textSize NOTIFY changed)
    Q_PROPERTY(double hoverX READ hoverX WRITE setHoverX NOTIFY pickedChanged)
    Q_PROPERTY(bool isPicked READ isPicked NOTIFY pickedChanged)
    Q_PROPERTY(double pickedStart READ pickedStart NOTIFY pickedChanged)
    Q_PROPERTY(QString pickedLabel READ pickedLabel NOTIFY pickedChanged)
    Q_PROPERTY(QString unit READ unit NOTIFY changed)

public:
    explicit HistoryChart(QQuickItem *parent = nullptr);

    void paint(QPainter *painter) override;

    QVariantList tracks() const { return m_source; }
    void setTracks(const QVariantList &tracks);
    double hoverX() const { return m_hoverX; }
    void setHoverX(double x);
    bool isPicked() const { return m_picked.has_value(); }
    double pickedStart() const { return m_picked ? m_picked->start : -1; }
    QString pickedLabel() const;
    QString unit() const { return !m_isBars || m_quantity == "tokens" ? QString() : highestBar() < 1000 ? "Wh" : "kWh"; }

    Q_INVOKABLE double pickedValue(const QString &track) const;

    static double niceStep(double top, int count);
    static QPainterPath monotone(const QList<QPointF> &points);

signals:
    void changed();
    void pickedChanged();

private:
    double highestBar() const;
    double top() const;
    QRectF plot() const;
    QFont font() const;
    void pick();
    void paintBars(QPainter *painter, const QRectF &area, double top) const;
    void paintLines(QPainter *painter, const QRectF &area, double top) const;
    void paintTimes(QPainter *painter, const QRectF &area) const;

    QVariantList m_source;
    QList<HistoryTrack> m_tracks;
    bool m_isBars = false;
    QString m_quantity;
    bool m_fills = false;
    QString m_range = QStringLiteral("day");
    double m_start = 0;
    double m_end = 1;
    double m_ceiling = 0;
    double m_textSize = 10;
    double m_hoverX = -1;
    std::optional<HistoryTrack::Point> m_picked;
};

class PanelColumns : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(double spacing MEMBER m_spacing NOTIFY changed)
    Q_PROPERTY(double twoColumnWidth MEMBER m_twoColumnWidth NOTIFY changed)

public:
    explicit PanelColumns(QQuickItem *parent = nullptr);

signals:
    void changed();

protected:
    void itemChange(ItemChange change, const ItemChangeData &data) override;
    void geometryChange(const QRectF &now, const QRectF &before) override;
    void updatePolish() override;

private:
    double m_spacing = 16;
    double m_twoColumnWidth = 820;
};
