#pragma once

#include <QObject>
#include <QPointer>
#include <QWindow>

class ScreenLock : public QObject {
    Q_OBJECT

public:
    explicit ScreenLock(QObject *parent = nullptr);
    bool isLocked() const { return m_isLocked; }

signals:
    void changed();

private slots:
    void setLocked(bool isLocked);

private:
    bool m_isLocked = false;
};

class Visibility : public QObject {
    Q_OBJECT

public:
    Visibility(QWindow *window, ScreenLock *lock, QObject *parent = nullptr);

    bool isVisible() const { return m_isVisible; }
    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void changed(bool isVisible);

private:
    void update();

    QPointer<QWindow> m_window;
    ScreenLock *m_lock;
    bool m_isVisible = false;
};
