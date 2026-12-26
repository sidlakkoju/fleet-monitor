#pragma once

#include "machine.h"

#include <QObject>
#include <functional>

class Vault : public QObject {
    Q_OBJECT

public:
    enum class Failure { Locked, Unreadable };

    using Loaded = std::function<void(const std::expected<QList<Machine>, Failure> &)>;
    using Saved = std::function<void(bool)>;

    using QObject::QObject;

    virtual void load(const Loaded &done) = 0;
    virtual void save(const QList<Machine> &machines, const Saved &done) = 0;
};

class MemoryVault : public Vault {
    Q_OBJECT

public:
    explicit MemoryVault(const QList<Machine> &machines = {}, QObject *parent = nullptr) : Vault(parent), machines(machines) {}

    void load(const Loaded &done) override { done(machines); }
    void save(const QList<Machine> &list, const Saved &done) override
    {
        if (!fails)
            machines = list;
        done(!fails);
    }

    QList<Machine> machines;
    bool fails = false;
};

class FileVault : public Vault {
    Q_OBJECT

public:
    explicit FileVault(const QString &path, QObject *parent = nullptr) : Vault(parent), m_path(path) {}

    void load(const Loaded &done) override;
    void save(const QList<Machine> &machines, const Saved &done) override;
    bool exists() const;

private:
    QString m_path;
};

class WalletVault : public Vault {
    Q_OBJECT

public:
    WalletVault(const QString &service, const QString &folder, QObject *parent = nullptr);

    void load(const Loaded &done) override;
    void save(const QList<Machine> &machines, const Saved &done) override;

private:
    bool wasUsed() const;
    void setUsed(bool used);

    QString m_service;
    QString m_marker;
    FileVault m_file;
    bool m_usesFile = false;
};
