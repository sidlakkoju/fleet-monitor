#include "items.h"

#include "dates.h"
#include "palette.h"
#include "units.h"

#include <QFontDatabase>
#include <QPainter>
#include <QPainterPath>
#include <QQuickWindow>
#include <algorithm>
#include <cmath>

namespace {

double scaleOf(const QQuickItem *item)
{
    return item->window() ? item->window()->effectiveDevicePixelRatio() : 1;
}

QColor faded(QColor color, double opacity)
{
    color.setAlphaF(float(color.alphaF() * opacity));
    return color;
}

}

double DotGraph::ceilingFor(double peak)
{
    double top = 64 * Units::kib;
    while (top < peak)
        top *= 2;
    return top;
}

void DotGraph::paint(QPainter *painter)
{
    const double scale = scaleOf(this), wide = width(), tall = height();
    const double pitch = std::max(std::floor(wide * scale / 120) / scale, 3.0);
    const int count = std::min(int((wide + pitch * 0.3) / pitch), TimeSeries::window);
    const double dot = std::max(std::round(pitch * scale * 0.7) / scale, 1 / scale);
    const int rows = std::max(int(tall / pitch), 1);
    if (count <= 0)
        return;
    const double left = std::round((wide - pitch * count + pitch - dot) * scale) / scale;
    const double bottom = std::floor(tall * scale) / scale;
    const auto rect = [&](int column, int row) {
        return QRectF(left + column * pitch, m_hangsDown ? row * pitch : bottom - (row + 1) * pitch, dot, dot);
    };

    QList<QRectF> floor;
    QList<QList<QRectF>> layers(rows);
    const auto values = m_series.columns(count);
    for (int column = 0; column < count; ++column) {
        if (!values[column]) {
            floor.append(rect(column, 0));
            continue;
        }
        const double share = m_ceiling > 0 ? std::clamp(*values[column] / m_ceiling, 0.0, 1.0) : 0;
        const int lit = std::max(int(std::round(share * rows)), 1);
        for (int row = 0; row < lit; ++row)
            layers[row].append(rect(column, row));
    }
    painter->setRenderHint(QPainter::Antialiasing, false);
    painter->setPen(Qt::NoPen);
    painter->setBrush(Palette::unlit());
    painter->drawRects(floor);
    for (int row = 0; row < rows; ++row) {
        const double place = double(row) / std::max(rows - 1, 1);
        painter->setBrush(m_usesRamp ? Palette::ramp(place) : faded(m_accent, 0.45 + 0.55 * place));
        painter->drawRects(layers[row]);
    }
}

void BlockMeter::setPercent(double percent)
{
    if (percent == m_percent || (std::isnan(percent) && std::isnan(m_percent)))
        return;
    m_percent = percent;
    emit changed();
    update();
}

void BlockMeter::setAccent(const QColor &accent)
{
    if (accent == m_accent)
        return;
    m_accent = accent;
    emit changed();
    update();
}

void BlockMeter::paint(QPainter *painter)
{
    const int count = std::max(int((width() + 2) / 7), 4);
    const double step = (width() + 2) / count;
    const double filled = std::isfinite(m_percent) ? std::clamp(m_percent / 100, 0.0, 1.0) * count : 0;
    painter->setRenderHint(QPainter::Antialiasing);
    painter->setPen(Qt::NoPen);
    for (int i = 0; i < count; ++i) {
        const QRectF rect(i * step, 0, step - 2, height());
        painter->setBrush(Palette::unlit());
        painter->drawRoundedRect(rect, 1.5, 1.5);
        const double share = std::clamp(filled - i, 0.0, 1.0);
        if (share <= 0.02)
            continue;
        const QColor color = m_accent.alpha() > 0 ? m_accent : Palette::ramp(double(i) / std::max(count - 1, 1));
        painter->setBrush(faded(color, share < 1 ? 0.25 + 0.75 * share : 1));
        painter->drawRoundedRect(rect, 1.5, 1.5);
    }
}

HistoryChart::HistoryChart(QQuickItem *parent) : QQuickPaintedItem(parent)
{
    setAntialiasing(true);
    connect(this, &HistoryChart::changed, this, [this] {
        pick();
        update();
    });
}

void HistoryChart::setTracks(const QVariantList &tracks)
{
    m_source = tracks;
    m_tracks.clear();
    for (const QVariant &track : tracks)
        m_tracks.append(HistoryTrack::fromMap(track.toMap()));
    emit changed();
}

void HistoryChart::setHoverX(double x)
{
    if (x == m_hoverX)
        return;
    m_hoverX = x;
    pick();
}

void HistoryChart::pick()
{
    const auto last = m_picked;
    m_picked.reset();
    const QRectF area = plot();
    if (m_hoverX >= area.left() && m_hoverX <= area.right() && area.width() > 0) {
        const double time = m_start + (m_hoverX - area.left()) / area.width() * (m_end - m_start);
        for (const HistoryTrack &track : m_tracks) {
            if (const HistoryTrack::Point *point = track.at(time)) {
                m_picked = *point;
                break;
            }
        }
    }
    if (m_picked == last)
        return;
    emit pickedChanged();
    update();
}

QString HistoryChart::pickedLabel() const
{
    if (!m_picked)
        return {};
    return m_isBars ? Dates::bar(m_picked->start, m_range) : Dates::point(m_picked->start, m_range);
}

double HistoryChart::pickedValue(const QString &id) const
{
    const auto track = std::ranges::find_if(m_tracks, [&](const HistoryTrack &t) { return t.id == id; });
    if (!m_picked || track == m_tracks.end())
        return -1;
    const HistoryTrack::Point *point = track->at(m_picked->middle());
    return point ? point->value : -1;
}

double HistoryChart::highestBar() const
{
    QHash<double, double> sums;
    double top = 0;
    for (const HistoryTrack &track : m_tracks) {
        for (const HistoryTrack::Point &point : track.points)
            top = std::max(top, sums[point.start] += point.value);
    }
    return top;
}

double HistoryChart::top() const
{
    if (m_ceiling > 0)
        return m_ceiling;
    if (m_isBars)
        return std::max(highestBar(), 1.0) * 1.08;
    double top = 0;
    for (const HistoryTrack &track : m_tracks) {
        for (const HistoryTrack::Point &point : track.points)
            top = std::max(top, point.value);
    }
    return std::max(top * 1.1, 1.0);
}

double HistoryChart::niceStep(double top, int count)
{
    const double rough = top / count, power = std::pow(10, std::floor(std::log10(rough)));
    for (const double factor : {1.0, 2.0, 2.5, 5.0}) {
        if (factor * power >= rough * 0.999)
            return factor * power;
    }
    return 10 * power;
}

QFont HistoryChart::font() const
{
    QFont font = QFontDatabase::systemFont(QFontDatabase::GeneralFont);
    font.setPixelSize(std::max(int(m_textSize), 6));
    return font;
}

QRectF HistoryChart::plot() const
{
    const QFontMetricsF metrics(font());
    const double left = metrics.horizontalAdvance(m_quantity == "tokens" ? "0000M" : "0000") + 6, below = metrics.height() + 4;
    return QRectF(left, 5, std::max(width() - left - 2, 0.0), std::max(height() - below - 5, 0.0));
}

void HistoryChart::paint(QPainter *painter)
{
    const QRectF area = plot();
    const double top = this->top();
    if (area.isEmpty() || m_end <= m_start)
        return;
    painter->setFont(font());
    const double size = m_isBars && unit() == "kWh" ? 1000 : 1, step = niceStep(top / size, 4);
    const QFontMetricsF metrics(font());
    for (double value = 0; value * size <= top * 1.001; value += step) {
        const double y = std::round(area.bottom() - value * size / top * area.height()) + 0.5;
        painter->setPen(QPen(Palette::unlit(), 1));
        painter->drawLine(QPointF(area.left(), y), QPointF(area.right(), y));
        painter->setPen(Palette::dim());
        const QString text = m_quantity == "tokens" ? Units::tokens(value) : QString::number(value, 'g', 4);
        painter->drawText(QPointF(area.left() - 6 - metrics.horizontalAdvance(text), y + metrics.ascent() / 2 - 1), text);
    }
    paintTimes(painter, area);
    painter->setRenderHint(QPainter::Antialiasing);
    if (m_isBars)
        paintBars(painter, area, top);
    else
        paintLines(painter, area, top);
}

void HistoryChart::paintTimes(QPainter *painter, const QRectF &area) const
{
    const QFontMetricsF metrics(font());
    const auto x = [&](const QDateTime &time) {
        return area.left() + (double(time.toMSecsSinceEpoch()) / 1000 - m_start) / (m_end - m_start) * area.width();
    };
    enum class Step { Hours, Days, Weeks, Months };
    const double span = m_end - m_start;
    const Step kind = span < 2.5 * 86400 ? Step::Hours : span < 11 * 86400 ? Step::Days : span < 80 * 86400 ? Step::Weeks : Step::Months;
    const int hours = span <= 8 * 3600 ? 1 : span <= 15 * 3600 ? 3 : 6;
    const QDateTime end = QDateTime::fromSecsSinceEpoch(qint64(m_end));
    QDateTime time = QDateTime::fromSecsSinceEpoch(qint64(m_start));
    if (kind == Step::Hours) {
        if (time.time().minute() != 0 || time.time().second() != 0)
            time = time.addSecs(3600 - time.time().minute() * 60 - time.time().second());
        while (time.time().hour() % hours != 0)
            time = time.addSecs(3600);
    } else if (time != time.date().startOfDay()) {
        time = time.date().addDays(kind == Step::Days ? 0 : 1).startOfDay();
    }
    const auto next = [&](const QDateTime &from) {
        switch (kind) {
        case Step::Hours: return from.addSecs(hours * 3600);
        case Step::Days: return from.addDays(1);
        case Step::Weeks: return from.addDays(7);
        default: return from.addMonths(2);
        }
    };
    double free = area.left() - 1;
    for (; time < end; time = next(time)) {
        const double at = std::round(x(time)) + 0.5;
        if (at >= area.left()) {
            painter->setPen(QPen(Palette::unlit(), 1));
            painter->drawLine(QPointF(at, area.top()), QPointF(at, area.bottom()));
        }
        const QString text = kind == Step::Hours ? Dates::hour(time)
            : kind == Step::Days                 ? QLocale::c().toString(time, "ddd")
            : kind == Step::Weeks                ? QLocale::c().toString(time, "MMM d")
                                                 : QLocale::c().toString(time, "MMM");
        const double wide = metrics.horizontalAdvance(text);
        const double left = kind == Step::Days ? (at + x(time.addDays(1)) - wide) / 2 : at + 3;
        if (left < free || left + wide > area.right() + 2)
            continue;
        free = left + wide + 6;
        painter->setPen(Palette::dim());
        painter->drawText(QPointF(left, area.bottom() + metrics.ascent() + 3), text);
    }
}

void HistoryChart::paintBars(QPainter *painter, const QRectF &area, double top) const
{
    QHash<double, double> sums;
    painter->setPen(Qt::NoPen);
    const double perSecond = area.width() / (m_end - m_start);
    for (const HistoryTrack &track : m_tracks) {
        for (const HistoryTrack::Point &point : track.points) {
            double &sum = sums[point.start];
            const double wide = (point.end - point.start) * perSecond, gap = std::min(wide * 0.2, 8.0);
            const double low = area.bottom() - sum / top * area.height();
            sum += point.value;
            const double high = area.bottom() - sum / top * area.height();
            const bool isDim = m_picked && m_picked->start != point.start;
            painter->setBrush(faded(track.color, (isDim ? 0.35 : 1) * (track.isEstimate ? 0.6 : 1)));
            painter->drawRect(QRectF(area.left() + (point.start - m_start) * perSecond + gap / 2, high, wide - gap, low - high));
        }
    }
}

QPainterPath HistoryChart::monotone(const QList<QPointF> &p)
{
    QPainterPath path;
    if (p.isEmpty())
        return path;
    path.moveTo(p[0]);
    const qsizetype n = p.size();
    if (n == 1)
        return path;
    QList<double> slopes(n - 1), tangents(n);
    for (qsizetype i = 0; i + 1 < n; ++i)
        slopes[i] = (p[i + 1].y() - p[i].y()) / std::max(p[i + 1].x() - p[i].x(), 1e-6);
    tangents[0] = slopes[0];
    tangents[n - 1] = slopes[n - 2];
    for (qsizetype i = 1; i + 1 < n; ++i) {
        const double a = slopes[i - 1], b = slopes[i];
        tangents[i] = a * b <= 0 ? 0 : 2 * a * b / (a + b);
    }
    for (qsizetype i = 0; i + 1 < n; ++i) {
        const double third = (p[i + 1].x() - p[i].x()) / 3;
        path.cubicTo(p[i].x() + third, p[i].y() + tangents[i] * third, p[i + 1].x() - third, p[i + 1].y() - tangents[i + 1] * third, p[i + 1].x(),
                     p[i + 1].y());
    }
    return path;
}

void HistoryChart::paintLines(QPainter *painter, const QRectF &area, double top) const
{
    const auto x = [&](double time) { return area.left() + (time - m_start) / (m_end - m_start) * area.width(); };
    const auto y = [&](double value) { return area.bottom() - std::clamp(value / top, 0.0, 1.0) * area.height(); };
    for (const HistoryTrack &track : m_tracks) {
        for (const auto &run : track.runs()) {
            QList<QPointF> points;
            for (const HistoryTrack::Point &point : run)
                points.append({x(point.middle()), y(point.value)});
            if (points.size() == 1) {
                painter->setPen(Qt::NoPen);
                painter->setBrush(track.color);
                painter->drawEllipse(points[0], 2.5, 2.5);
                continue;
            }
            const QPainterPath line = monotone(points);
            if (m_fills) {
                QPainterPath fill = line;
                fill.lineTo(points.last().x(), area.bottom());
                fill.lineTo(points.first().x(), area.bottom());
                fill.closeSubpath();
                painter->fillPath(fill, faded(track.color, 0.18));
            }
            painter->setBrush(Qt::NoBrush);
            painter->setPen(QPen(track.color, 2, track.isDashed ? Qt::DashLine : Qt::SolidLine, track.isDashed ? Qt::FlatCap : Qt::RoundCap, Qt::RoundJoin));
            painter->drawPath(line);
        }
    }
    if (m_picked) {
        const double at = std::round(x(m_picked->middle())) + 0.5;
        painter->setPen(QPen(faded(Palette::dim(), 0.6), 1));
        painter->drawLine(QPointF(at, area.top()), QPointF(at, area.bottom()));
    }
}

PanelColumns::PanelColumns(QQuickItem *parent) : QQuickItem(parent)
{
    connect(this, &PanelColumns::changed, this, &QQuickItem::polish);
}

void PanelColumns::itemChange(ItemChange change, const ItemChangeData &data)
{
    if (change == ItemChildAddedChange) {
        connect(data.item, &QQuickItem::implicitHeightChanged, this, &QQuickItem::polish);
        connect(data.item, &QQuickItem::visibleChanged, this, &QQuickItem::polish);
        polish();
    } else if (change == ItemChildRemovedChange) {
        data.item->disconnect(this);
        polish();
    }
    QQuickItem::itemChange(change, data);
}

void PanelColumns::geometryChange(const QRectF &now, const QRectF &before)
{
    QQuickItem::geometryChange(now, before);
    if (now.width() != before.width())
        polish();
}

void PanelColumns::updatePolish()
{
    const bool isWide = width() >= m_twoColumnWidth;
    const double half = std::floor((width() - m_spacing) / 2);
    double bottoms[2] = {0, 0};
    for (QQuickItem *child : childItems()) {
        const QVariant wanted = child->property("column");
        if (!wanted.isValid() || !child->isVisible())
            continue;
        const int column = isWide ? wanted.toInt() : -1;
        child->setWidth(column < 0 ? width() : half);
        const double tall = child->implicitHeight();
        const double top = column < 0 ? std::max(bottoms[0], bottoms[1]) : bottoms[column];
        child->setPosition({column == 1 ? half + m_spacing : 0, top});
        child->setHeight(tall);
        const double bottom = tall > 0 ? top + tall + m_spacing : top;
        if (column < 0)
            bottoms[0] = bottoms[1] = bottom;
        else
            bottoms[column] = bottom;
    }
    setImplicitHeight(std::max(0.0, std::max(bottoms[0], bottoms[1]) - m_spacing));
}
