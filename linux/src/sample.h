#pragma once

#include "agentproblem.h"

#include <QJsonObject>
#include <QVariantMap>
#include <expected>

struct Sample {
    static constexpr int supportedVersion = 1;

    double time = 0;
    bool detail = false;
    QVariantMap data;

    double number(const char *section, const char *key) const;

    static std::expected<Sample, AgentProblem> decode(const QByteArray &json);
    static std::expected<Sample, AgentProblem> decode(const QJsonObject &json);
};

std::expected<QJsonObject, AgentProblem> decodeReply(const QByteArray &json);
AgentProblem checkVersion(const QJsonObject &json);
QVariantList sampleWarnings(const QVariantMap &sample);
