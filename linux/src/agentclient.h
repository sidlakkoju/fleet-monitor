#pragma once

#include "source.h"

#include <QNetworkAccessManager>
#include <QTimer>
#include <QWebSocket>

class AgentClient : public Source {
    Q_OBJECT

public:
    static constexpr int timeout = 5000;
    static constexpr qint64 maxReplyLength = 16 << 20;

    explicit AgentClient(QObject *parent = nullptr);

    void get(const Machine &machine, const QString &path, const QUrlQuery &query, QObject *context, const JsonReply &reply) override;
    LiveStream *stream(const Machine &machine, int interval, QObject *parent) override;
    void rest() override;

    static QNetworkRequest request(const Machine &machine, const QString &scheme, const QString &path, const QUrlQuery &query);
    static void harden(QNetworkAccessManager &network);

private:
    QNetworkAccessManager m_network;
};

class SocketStream : public LiveStream {
    Q_OBJECT

public:
    SocketStream(AgentClient *client, const Machine &machine, int interval, QObject *parent);
    ~SocketStream() override;

private:
    void open();
    void fail(const AgentProblem &problem);
    void explain();

    AgentClient *m_client;
    Machine m_machine;
    int m_interval;
    QWebSocket m_socket;
    QTimer m_watchdog;
    QTimer m_retry;
    Backoff m_backoff{1, 30};
    bool m_isOpen = false;
    bool m_wasConnected = false;
};
