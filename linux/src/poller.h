#pragma once

#include "source.h"

#include <QElapsedTimer>
#include <QTimer>

class Poller : public QObject {
    Q_OBJECT

public:
    using Done = std::function<void(bool)>;
    using Fetch = std::function<void(QObject *, const Done &)>;

    Poller(int interval, Fetch fetch, QObject *parent) : QObject(parent), m_interval(interval), m_fetch(std::move(fetch))
    {
        m_timer.setSingleShot(true);
        connect(&m_timer, &QTimer::timeout, this, &Poller::step);
        m_timer.start(0);
    }

private:
    void step()
    {
        m_clock.start();
        m_fetch(this, [this](bool succeeded) {
            if (succeeded) {
                m_backoff.reset();
                m_timer.start(std::max<int>(m_interval - int(m_clock.elapsed()), 500));
            } else {
                m_timer.start(int(m_backoff.fail() * 1000));
            }
        });
    }

    int m_interval;
    Fetch m_fetch;
    QTimer m_timer;
    QElapsedTimer m_clock;
    Backoff m_backoff{5, 30};
};
