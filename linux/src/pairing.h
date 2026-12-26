#pragma once

#include "agentproblem.h"
#include "links.h"

#include <QDateTime>
#include <QObject>
#include <QTcpSocket>
#include <QTimer>
#include <functional>

struct PairingReply {
    QString name;
    QString token;
    bool operator==(const PairingReply &) const = default;
};

struct PairingProblem {
    enum Kind { Expired, Used, Wrong, SlowDown, Unreachable, OldAgent, Refused, Failed, ReplyLost, BadReply, NotSaved, Locked };

    Kind kind = BadReply;
    int seconds = 0;
    AgentProblem::Kind reason = AgentProblem::None;

    static PairingProblem fromStatus(int status, const QString &reason, const QByteArray &retryAfter);

    QString title() const;
    QString text() const;
    bool canTryAgain() const { return kind == SlowDown || kind == Unreachable || kind == Locked; }
    bool needsNewCode() const { return !canTryAgain(); }

    bool operator==(const PairingProblem &) const = default;
};

using PairingResult = std::expected<PairingReply, PairingProblem>;

PairingResult readPairingReply(const QByteArray &body, int status, const QByteArray &retryAfter);

class PairingExchange : public QObject {
    Q_OBJECT

public:
    static constexpr int timeout = 8000;
    static constexpr int maxReplyLength = 16384;

    using QObject::QObject;

    virtual void start(const PairingLink &link);

signals:
    void finished(const PairingResult &result);

private:
    void finish(const PairingResult &result);
    void read(bool isClosed);

    QTcpSocket *m_socket = nullptr;
    QTimer m_timer;
    QByteArray m_received;
    bool m_wasSent = false;
};

class Pairing : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString phase READ phase NOTIFY changed)
    Q_PROPERTY(QString problemTitle READ problemTitle NOTIFY changed)
    Q_PROPERTY(QString problemText READ problemText NOTIFY changed)
    Q_PROPERTY(bool canTryAgain READ canTryAgain NOTIFY changed)
    Q_PROPERTY(bool needsNewCode READ needsNewCode NOTIFY changed)
    Q_PROPERTY(int secondsLeft READ secondsLeft NOTIFY changed)
    Q_PROPERTY(QString name READ name CONSTANT)
    Q_PROPERTY(QString address READ address CONSTANT)

public:
    enum class Phase { Ready, Working, Done, Cancelled, Failed };
    using Save = std::function<void(const PairingReply &, const std::function<void(bool)> &)>;

    Pairing(const PairingLink &link, PairingExchange *exchange, std::function<bool()> isReady, Save save, QObject *parent);

    Q_INVOKABLE void start();
    void cancel();

    const PairingLink &link() const { return m_link; }
    Phase state() const { return m_phase; }
    PairingProblem problem() const { return m_problem; }
    QString phase() const;
    QString problemTitle() const { return m_phase == Phase::Failed ? m_problem.title() : QString(); }
    QString problemText() const { return m_phase == Phase::Failed ? m_problem.text() : QString(); }
    bool canTryAgain() const { return m_phase == Phase::Failed && m_problem.canTryAgain(); }
    bool needsNewCode() const { return m_phase == Phase::Failed && m_problem.needsNewCode(); }
    int secondsLeft() const;
    QString name() const { return m_link.displayName(); }
    QString address() const { return m_link.address.fullText(); }

signals:
    void changed();

private:
    void set(Phase phase, const PairingProblem &problem = {});
    void finish(const PairingResult &result);

    PairingLink m_link;
    PairingExchange *m_exchange;
    std::function<bool()> m_isReady;
    Save m_save;
    Phase m_phase = Phase::Ready;
    PairingProblem m_problem;
    QDateTime m_retryAt;
    QTimer m_countdown;
};
