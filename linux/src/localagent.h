#pragma once

#include "source.h"

#include <QHash>
#include <QPointer>
#include <QProcess>
#include <QTimer>

class LocalAgent : public Source {
    Q_OBJECT

public:
    static constexpr int timeout = 8000;

    explicit LocalAgent(const QString &program, QObject *parent = nullptr);
    ~LocalAgent() override;

    void get(const Machine &machine, const QString &path, const QUrlQuery &query, QObject *context, const JsonReply &reply) override;
    LiveStream *stream(const Machine &machine, int interval, QObject *parent) override;

    static QString findProgram();
    static Machine machine();
    static QStringList hosts();

private:
    friend class LocalStream;

    struct Request {
        QPointer<QObject> context;
        JsonReply reply;
        bool repeats;
    };

    int send(const QString &path, QObject *context, const JsonReply &reply, bool repeats);
    void cancel(int id);
    void read();
    void failAll();
    bool ensureRunning();

    QString m_program;
    QProcess m_process;
    QHash<int, Request> m_requests;
    int m_lastID = 0;
};

class LocalStream : public LiveStream {
    Q_OBJECT

public:
    LocalStream(LocalAgent *agent, int interval, QObject *parent);
    ~LocalStream() override;

private:
    void open();
    void close();
    void fail(const AgentProblem &problem);

    QPointer<LocalAgent> m_agent;
    int m_interval;
    int m_request = 0;
    QTimer m_watchdog;
    QTimer m_retry;
    Backoff m_backoff{1, 30};
};
