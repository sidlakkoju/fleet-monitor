#include "links.h"

#include <QHash>
#include <QUrl>
#include <algorithm>
#include <optional>

namespace {

constexpr int maxLinkLength = 2048;
constexpr int maxTextLength = 16384;
constexpr int usualCodeLength = 16;

struct Wording {
    QString notALink, missing, repeated, badName, badSecret, badAddress;
};

struct Fields {
    QString name;
    MachineAddress address;
    QString secret;
};

std::expected<Fields, QString> parseFields(const QString &text, const QString &scheme, const QString &action, const QString &secretKey,
                                           bool (*isValid)(const QString &), const Wording &words)
{
    const QUrl url(text, QUrl::StrictMode);
    if (text.toUtf8().size() > maxLinkLength || !url.isValid() || url.scheme() != scheme || url.host().toLower() != action
        || !url.userInfo().isEmpty() || url.port() != -1 || url.hasFragment() || !(url.path().isEmpty() || url.path() == "/"))
        return std::unexpected(words.notALink);

    const QStringList known{"name", "host", "port", secretKey};
    QHash<QString, QString> fields;
    for (const auto &[key, value] : QUrlQuery(url).queryItems(QUrl::FullyDecoded)) {
        if (!known.contains(key))
            continue;
        if (fields.contains(key))
            return std::unexpected(words.repeated.arg(key));
        fields.insert(key, value);
    }
    for (const QString &key : {QStringLiteral("host"), secretKey}) {
        if (fields.value(key).isEmpty())
            return std::unexpected(words.missing.arg(key));
    }
    if (!isValid(fields[secretKey]))
        return std::unexpected(words.badSecret);

    int port = MachineAddress::defaultPort;
    if (fields.contains("port")) {
        port = MachineAddress::parsePort(fields["port"]);
        if (port == 0)
            return std::unexpected(words.badAddress.arg(MachineAddress::text(MachineAddress::Problem::BadPort)));
    }
    const auto address = MachineAddress::make(fields["host"], port);
    if (!address)
        return std::unexpected(words.badAddress.arg(MachineAddress::text(address.error())));
    const QString name = Machine::cleanName(fields.value("name"));
    if (name.size() > Machine::maxNameLength)
        return std::unexpected(words.badName);
    return Fields{name, *address, fields[secretKey]};
}

bool isInvisible(QChar c)
{
    return c == u'\u00AD' || c == u'\u200B' || c == u'\u200C' || c == u'\u200D' || c == u'\u2060' || c == u'\uFEFF';
}

bool isNewline(QChar c)
{
    return c == u'\n' || c == u'\r' || c == u'\u2028' || c == u'\u2029' || c == u'\u0085' || c == u'\v' || c == u'\f';
}

QString takeToken(QStringView &text)
{
    qsizetype size = 0;
    while (size < text.size() && (text[size].isLetterOrNumber() || QStringView(u"-_.~%&=?/:+#@").contains(text[size])))
        ++size;
    const QString token = text.first(size).toString();
    text = text.sliced(size);
    return token;
}

std::optional<QString> takeContinuation(const QString &link, QStringView &text)
{
    qsizetype gap = 0;
    int breaks = 0;
    while (gap < text.size() && text[gap].isSpace())
        breaks += isNewline(text[gap++]);
    if (gap == 0 || breaks > 1)
        return {};
    QStringView rest = text.sliced(gap);
    if (breaks == 1) {
        while (!rest.isEmpty() && (rest.front() == u'>' || rest.front() == u' '))
            rest = rest.sliced(1);
    }
    const QString token = takeToken(rest);
    if (token.isEmpty())
        return {};
    const auto accept = [&] {
        text = rest;
        return token;
    };
    if (token.contains(u'=') && (token.contains(u'&') || link.endsWith(u'&') || link.endsWith(u'?')))
        return accept();
    if (breaks != 1)
        return {};
    if (!link.contains("code=") && !link.contains("token="))
        return accept();
    const bool isAlone = rest.isEmpty() || isNewline(rest.front());
    const QString open = link.section(u'&', -1);
    if (isAlone && open.startsWith("code=") && PairingLink::isValidCode(token) && open.size() - 5 + token.size() <= usualCodeLength)
        return accept();
    return {};
}

const QStringList &schemes()
{
    static const QStringList list{"fleety://", "fleetmonitor://"};
    return list;
}

QStringList candidates(QString text)
{
    text.removeIf(isInvisible);
    text.replace("\r\n", "\n").replace("&amp;", "&");
    QList<qsizetype> starts;
    for (const QString &scheme : schemes()) {
        for (qsizetype at = text.indexOf(scheme, 0, Qt::CaseInsensitive); at >= 0; at = text.indexOf(scheme, at + scheme.size(), Qt::CaseInsensitive))
            starts.append(at);
    }
    std::ranges::sort(starts);
    QStringList found;
    for (qsizetype i = 0; i < starts.size(); ++i) {
        const qsizetype end = i + 1 < starts.size() ? starts[i + 1] : text.size();
        QStringView rest = QStringView(text).sliced(starts[i], end - starts[i]);
        QString link = takeToken(rest);
        while (const auto more = takeContinuation(link, rest))
            link += *more;
        while (!link.isEmpty() && QStringView(u".:?&,").contains(link.back()))
            link.chop(1);
        if (!schemes().contains(link.toLower()))
            found.append(link);
    }
    return found;
}

}

bool PairingLink::isValidCode(QStringView code)
{
    return !code.isEmpty() && code.size() <= maxCodeLength
        && std::ranges::all_of(code, [](QChar c) { return (c >= u'0' && c <= u'9') || (c >= u'a' && c <= u'z'); });
}

std::expected<PairingLink, QString> PairingLink::parse(const QString &text)
{
    static const Wording words{"This is not a complete setup code.",
                               "The setup code is incomplete. It has no %1.",
                               "The setup code has more than one %1.",
                               "The name in the setup code is too long.",
                               "The setup code has characters that do not belong there.",
                               "The address in the setup code is not valid. %1"};
    return parseFields(text, "fleety", "pair", "code", [](const QString &code) { return isValidCode(code); }, words)
        .transform([](const Fields &f) { return PairingLink{f.name, f.address, f.secret}; });
}

std::expected<MachineLink, QString> MachineLink::parse(const QString &text)
{
    static const Wording words{"This is not a Fleety setup link.",
                               "The link has no %1.",
                               "The link has more than one %1.",
                               "The name in the link is too long.",
                               "The token in the link is not valid.",
                               "The address in the link is not valid. %1"};
    return parseFields(text.trimmed(), "fleetmonitor", "add", "token", Machine::isValidToken, words)
        .transform([](const Fields &f) { return MachineLink{f.name.isEmpty() ? f.address.host : f.name, f.address, f.secret}; });
}

std::expected<SetupLink, QString> findSetupLink(const QString &text)
{
    if (text.toUtf8().size() > maxTextLength)
        return std::unexpected(QStringLiteral("This text is too long. Copy only the setup code."));
    QList<std::expected<SetupLink, QString>> found;
    for (const QString &candidate : candidates(text)) {
        std::expected<SetupLink, QString> result;
        if (candidate.startsWith("fleety:", Qt::CaseInsensitive))
            result = PairingLink::parse(candidate);
        else
            result = MachineLink::parse(candidate);
        if (!found.contains(result))
            found.append(result);
    }
    if (found.isEmpty())
        return std::unexpected(QStringLiteral("There is no setup code here. It starts with fleety://pair, like the line the agent prints."));
    if (found.size() > 1)
        return std::unexpected(QStringLiteral("There are several different setup codes here. Copy only the newest one."));
    return found.first();
}

bool looksLikeSetupLink(const QString &argument)
{
    const QString text = argument.trimmed();
    return text.startsWith("fleety:", Qt::CaseInsensitive) || text.startsWith("fleetmonitor:", Qt::CaseInsensitive);
}
