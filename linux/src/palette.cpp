#include "palette.h"

#include <algorithm>
#include <array>

QColor Palette::ramp(double position)
{
    static constexpr double stops[3][3] = {{0.27, 0.84, 0.50}, {0.96, 0.82, 0.30}, {0.98, 0.38, 0.38}};
    const double x = std::clamp(position, 0.0, 1.0) * 2;
    const int i = std::min(int(x), 1);
    const double f = x - i;
    const auto mix = [&](int c) { return float(stops[i][c] + (stops[i + 1][c] - stops[i][c]) * f); };
    return QColor::fromRgbF(mix(0), mix(1), mix(2));
}

QColor Palette::part(const QString &id)
{
    if (id == "cpu")
        return QColor::fromRgbF(0.18f, 0.61f, 0.88f);
    if (id == "gpu")
        return QColor::fromRgbF(0.44f, 0.66f, 0.23f);
    if (id == "memory")
        return QColor::fromRgbF(0.60f, 0.44f, 0.91f);
    if (id == "system")
        return QColor::fromRgbF(0.85f, 0.47f, 0.25f);
    return dim();
}

QColor Palette::machine(int index)
{
    static const std::array colors{QColor::fromRgbF(0.20f, 0.55f, 0.93f), QColor::fromRgbF(0.91f, 0.40f, 0.14f), QColor::fromRgbF(0.00f, 0.66f, 0.53f),
                                   QColor::fromRgbF(0.82f, 0.56f, 0.02f), QColor::fromRgbF(0.89f, 0.30f, 0.55f), QColor::fromRgbF(0.04f, 0.67f, 0.14f),
                                   QColor::fromRgbF(0.60f, 0.53f, 0.94f), QColor::fromRgbF(0.92f, 0.38f, 0.39f)};
    return index >= 0 && index < int(colors.size()) ? colors[size_t(index)] : dim();
}

QColor Palette::provider(const QString &id)
{
    if (id == "claude")
        return QColor(0xD9, 0x77, 0x57);
    if (id == "codex")
        return QColor(0x19, 0xB3, 0x8A);
    if (id == "grok")
        return QColor(0x8F, 0x85, 0xF5);
    return QColor(0x9C, 0xA6, 0xB3);
}

QColor Palette::window(const QString &provider, int index)
{
    return index == 0 ? Palette::provider(provider) : index == 1 ? QColor(0xE6, 0xEB, 0xF0) : QColor(0x9C, 0xA6, 0xB3);
}

int Palette::providerRank(const QString &id)
{
    const qsizetype at = QStringList{"claude", "codex", "grok"}.indexOf(id);
    return at < 0 ? 3 : int(at);
}
