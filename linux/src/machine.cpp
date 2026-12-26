#include "machine.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QStringList>
#include <QUuid>
#include <algorithm>

namespace {

bool isDigit(QChar c) { return c >= u'0' && c <= u'9'; }

bool isLabel(const QString &label)
{
    return !label.isEmpty() && label.size() <= 63 && !label.startsWith(u'-') && !label.endsWith(u'-')
        && std::ranges::all_of(label, [](QChar c) { return isDigit(c) || (c >= u'a' && c <= u'z') || c == u'-'; });
}

bool isAllowed(const QList<int> &octets)
{
    if (octets[0] == 100 && octets[1] >= 64 && octets[1] <= 127)
        return true;
#ifdef FLEETY_DEBUG
    return octets == QList<int>{127, 0, 0, 1};
#else
    return false;
#endif
}

}

std::expected<MachineAddress, MachineAddress::Problem> MachineAddress::make(const QString &rawHost, int port)
{
    QString host = rawHost.trimmed().toLower();
    if (host.endsWith(u'.'))
        host.chop(1);
    if (host.isEmpty())
        return std::unexpected(Problem::Empty);
    if (host.size() > 253)
        return std::unexpected(Problem::Malformed);
    const QStringList labels = host.split(u'.');
    if (!std::ranges::all_of(labels, isLabel))
        return std::unexpected(Problem::Malformed);
    if (std::ranges::all_of(labels, [](const QString &label) { return std::ranges::all_of(label, isDigit); })) {
        QList<int> octets;
        for (const QString &label : labels) {
            const int octet = label.toInt();
            if (label.size() > 3 || octet > 255 || QString::number(octet) != label)
                return std::unexpected(Problem::Malformed);
            octets.append(octet);
        }
        if (octets.size() != 4)
            return std::unexpected(Problem::Malformed);
        if (!isAllowed(octets))
            return std::unexpected(Problem::NotTailnet);
    } else if (labels.size() > 1 && (labels.size() < 3 || !host.endsWith(".ts.net"))) {
        return std::unexpected(Problem::NotTailnet);
    }
    if (port < 1 || port > 65535)
        return std::unexpected(Problem::BadPort);
    return MachineAddress{host, port};
}

std::expected<MachineAddress, MachineAddress::Problem> MachineAddress::parse(const QString &text)
{
    const QStringList parts = text.trimmed().split(u':');
    if (parts.size() == 1)
        return make(parts[0]);
    if (parts.size() > 2)
        return std::unexpected(Problem::Malformed);
    const int port = parsePort(parts[1]);
    if (port == 0)
        return std::unexpected(Problem::BadPort);
    return make(parts[0], port);
}

int MachineAddress::parsePort(const QString &text)
{
    if (text.isEmpty() || text.size() > 5 || !std::ranges::all_of(text, isDigit))
        return 0;
    const int port = text.toInt();
    return port <= 65535 ? port : 0;
}

QString MachineAddress::text(Problem problem)
{
    switch (problem) {
    case Problem::Empty: return QStringLiteral("Enter an address.");
    case Problem::Malformed: return QStringLiteral("This is not a valid IPv4 address or machine name.");
    case Problem::BadPort: return QStringLiteral("The port must be between 1 and 65535.");
    case Problem::NotTailnet: return QStringLiteral("Use a Tailscale address: 100.x.y.z, a machine name, or a name ending in .ts.net.");
    }
    return {};
}

QUrl MachineAddress::url(const QString &scheme, const QString &path, const QUrlQuery &query) const
{
    QUrl url;
    url.setScheme(scheme);
    url.setHost(host);
    url.setPort(port);
    url.setPath(path);
    if (!query.isEmpty())
        url.setQuery(query);
    return url;
}

const QString Machine::localID = QStringLiteral("local");

QString Machine::newID()
{
    return QUuid::createUuid().toString(QUuid::WithoutBraces);
}

QString Machine::cleanName(const QString &raw)
{
    QString name;
    for (const char32_t c : raw.toUcs4()) {
        switch (QChar::category(c)) {
        case QChar::Other_Control:
        case QChar::Other_Format:
        case QChar::Other_Surrogate:
        case QChar::Other_NotAssigned:
        case QChar::Separator_Line:
        case QChar::Separator_Paragraph: break;
        default: name += QChar::fromUcs4(c);
        }
    }
    return name.trimmed();
}

bool Machine::isValidToken(const QString &token)
{
    return !token.isEmpty() && token.size() <= maxTokenLength && std::ranges::all_of(token, [](QChar c) { return c > u' ' && c < u'\x7f'; });
}

QByteArray Machine::encode(const QList<Machine> &machines)
{
    QJsonArray list;
    for (const Machine &m : machines)
        list.append(QJsonObject{{"id", m.id}, {"name", m.name}, {"host", m.address.host}, {"port", m.address.port}, {"token", m.token}});
    return QJsonDocument(list).toJson(QJsonDocument::Compact);
}

std::expected<QList<Machine>, bool> Machine::decode(const QByteArray &data)
{
    const QJsonDocument doc = QJsonDocument::fromJson(data);
    if (!doc.isArray())
        return std::unexpected(false);
    QList<Machine> machines;
    for (const QJsonValue &value : doc.array()) {
        const QJsonObject o = value.toObject();
        const auto address = MachineAddress::make(o["host"].toString(), o["port"].toInt());
        const Machine machine{o["id"].toString(), o["name"].toString(), address.value_or(MachineAddress{}), o["token"].toString()};
        if (!address || machine.id.isEmpty() || !isValidToken(machine.token))
            return std::unexpected(false);
        machines.append(machine);
    }
    return machines;
}
