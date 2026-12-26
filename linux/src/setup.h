#pragma once

#include "settings.h"

#include <QObject>
#include <QProcess>
#include <QQueue>
#include <QTimer>
#include <QVariantMap>

class Setup : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool isReady READ isReady NOTIFY changed)
    Q_PROPERTY(QString busy READ busy NOTIFY changed)
    Q_PROPERTY(QString problem READ problem NOTIFY changed)
    Q_PROPERTY(bool canMonitor READ canMonitor NOTIFY changed)
    Q_PROPERTY(bool monitors READ monitors NOTIFY changed)
    Q_PROPERTY(bool readsAI READ readsAI NOTIFY changed)
    Q_PROPERTY(QString aiTools READ aiTools NOTIFY changed)
    Q_PROPERTY(QVariantList steps READ steps NOTIFY stepsChanged)
    Q_PROPERTY(bool canPair READ canPair NOTIFY changed)
    Q_PROPERTY(QString pairingLink READ pairingLink NOTIFY changed)
    Q_PROPERTY(QStringList pairingCode READ pairingCode NOTIFY changed)
    Q_PROPERTY(bool isWatching READ isWatching WRITE setIsWatching NOTIFY changed)

public:
    explicit Setup(const QString &program, AppSettings *settings, QObject *parent = nullptr);
    ~Setup() override;

    bool isReady() const { return !m_status.isEmpty(); }
    QString busy() const { return m_busy; }
    QString problem() const { return m_problem; }
    bool canMonitor() const { return monitoring()["supported"].toBool(); }
    bool monitors() const { return monitoring()["on"].toBool(); }
    bool readsAI() const { return monitors() && m_status["ai"].toMap()["on"].toBool(); }
    QString aiTools() const;
    QVariantList steps() const { return m_steps; }
    bool canPair() const { return monitors() && monitoring()["answers"].toBool(); }
    QString pairingLink() const { return m_pairing["link"].toString(); }
    QStringList pairingCode() const { return m_pairing["qr"].toStringList(); }
    bool isWatching() const { return m_watch.isActive(); }
    void setIsWatching(bool watches);

    void start();

    Q_INVOKABLE void setMonitors(bool on);
    Q_INVOKABLE void setReadsAI(bool on);
    Q_INVOKABLE void take(const QString &step);
    Q_INVOKABLE void showCode();

signals:
    void changed();
    void stepsChanged();
    void wanted();
    void finished(const QString &action);

private:
    struct Action {
        QString name;
        QString from;
    };

    QVariantMap monitoring() const { return m_status["monitoring"].toMap(); }
    void run(const QString &from, const QStringList &actions);
    void next();
    void finish();
    void greet();
    void updateSteps();
    QVariantList findSteps() const;

    QString m_program;
    AppSettings *m_settings;
    QProcess m_process;
    QQueue<Action> m_queue;
    Action m_current;
    QString m_busy;
    QString m_problem;
    QVariantMap m_status;
    QVariantList m_steps;
    QVariantMap m_pairing;
    QTimer m_watch;
    QTimer m_pairingEnd;
    bool m_hasGreeted = false;
};
