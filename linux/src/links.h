#pragma once

#include "machine.h"

#include <QStringList>
#include <variant>

struct PairingLink {
    static constexpr int maxCodeLength = 64;

    QString name;
    MachineAddress address;
    QString code;

    QString displayName() const { return name.isEmpty() ? address.host : name; }

    static std::expected<PairingLink, QString> parse(const QString &text);
    static bool isValidCode(QStringView code);

    bool operator==(const PairingLink &) const = default;
};

struct MachineLink {
    QString name;
    MachineAddress address;
    QString token;

    static std::expected<MachineLink, QString> parse(const QString &text);

    bool operator==(const MachineLink &) const = default;
};

using SetupLink = std::variant<PairingLink, MachineLink>;

std::expected<SetupLink, QString> findSetupLink(const QString &text);
bool looksLikeSetupLink(const QString &argument);
