#pragma once

#include <QByteArray>
#include <QJsonObject>
#include <QList>
#include <QString>
#include <QUrl>
#include <QUrlQuery>
#include <expected>

struct MachineAddress {
    enum class Problem { Empty, Malformed, BadPort, NotTailnet };

    static constexpr int defaultPort = 9977;

    QString host;
    int port = defaultPort;

    static std::expected<MachineAddress, Problem> make(const QString &host, int port = defaultPort);
    static std::expected<MachineAddress, Problem> parse(const QString &text);
    static int parsePort(const QString &text);
    static QString text(Problem problem);

    QString text() const { return port == defaultPort ? host : fullText(); }
    QString fullText() const { return host + u':' + QString::number(port); }
    QUrl url(const QString &scheme, const QString &path, const QUrlQuery &query = {}) const;

    bool operator==(const MachineAddress &) const = default;
};

struct Machine {
    static constexpr int maxNameLength = 40;
    static constexpr int maxTokenLength = 512;
    static const QString localID;

    QString id;
    QString name;
    MachineAddress address;
    QString token;

    bool isLocal() const { return id == localID; }

    static QString newID();
    static QString cleanName(const QString &raw);
    static bool isValidToken(const QString &token);

    static QByteArray encode(const QList<Machine> &machines);
    static std::expected<QList<Machine>, bool> decode(const QByteArray &data);

    bool operator==(const Machine &) const = default;
};
