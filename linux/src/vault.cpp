#include "vault.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <qt6keychain/keychain.h>

namespace {

constexpr auto privateFile = QFile::ReadOwner | QFile::WriteOwner;

bool makePrivateFolder(const QString &path)
{
    return QDir().mkpath(path) && QFile::setPermissions(path, privateFile | QFile::ExeOwner);
}

const QString account = QStringLiteral("machines");

}

bool FileVault::exists() const
{
    return QFile::exists(m_path);
}

void FileVault::load(const Loaded &done)
{
    QFile file(m_path);
    if (!file.exists()) {
        done(QList<Machine>{});
        return;
    }
    if (!file.open(QFile::ReadOnly)) {
        done(std::unexpected(Failure::Locked));
        return;
    }
    file.setPermissions(privateFile);
    const auto machines = Machine::decode(file.readAll());
    if (machines)
        done(*machines);
    else
        done(std::unexpected(Failure::Unreadable));
}

void FileVault::save(const QList<Machine> &machines, const Saved &done)
{
    if (machines.isEmpty()) {
        done(!exists() || QFile::remove(m_path));
        return;
    }
    QSaveFile file(m_path);
    done(makePrivateFolder(QFileInfo(m_path).path()) && file.open(QFile::WriteOnly) && file.setPermissions(privateFile)
         && file.write(Machine::encode(machines)) > 0 && file.commit());
}

WalletVault::WalletVault(const QString &service, const QString &folder, QObject *parent)
    : Vault(parent), m_service(service), m_marker(folder + "/uses-wallet"), m_file(folder + "/machines.json")
{
}

bool WalletVault::wasUsed() const
{
    return QFile::exists(m_marker);
}

void WalletVault::setUsed(bool used)
{
    if (!used) {
        QFile::remove(m_marker);
    } else if (!wasUsed() && makePrivateFolder(QFileInfo(m_marker).path())) {
        QFile marker(m_marker);
        if (marker.open(QFile::WriteOnly))
            marker.setPermissions(privateFile);
    }
}

static bool hasWallet()
{
    static const QStringList wallets{"org.freedesktop.secrets", "org.kde.kwalletd6", "org.kde.kwalletd5"};
    const QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return false;
    const QStringList names = bus.interface()->registeredServiceNames().value() + bus.interface()->activatableServiceNames().value();
    return std::ranges::any_of(wallets, [&](const QString &wallet) { return names.contains(wallet); });
}

void WalletVault::load(const Loaded &done)
{
    m_usesFile = m_file.exists();
    if (m_usesFile) {
        m_file.load(done);
        return;
    }
    if (!wasUsed() && !hasWallet()) {
        m_usesFile = true;
        done(QList<Machine>{});
        return;
    }
    auto *job = new QKeychain::ReadPasswordJob(m_service, this);
    job->setKey(account);
    connect(job, &QKeychain::Job::finished, this, [this, job, done] {
        switch (job->error()) {
        case QKeychain::NoError:
            if (const auto machines = Machine::decode(job->binaryData()))
                done(*machines);
            else
                done(std::unexpected(Failure::Unreadable));
            break;
        case QKeychain::EntryNotFound: done(QList<Machine>{}); break;
        case QKeychain::NoBackendAvailable:
        case QKeychain::NotImplemented:
            if (wasUsed()) {
                done(std::unexpected(Failure::Locked));
            } else {
                m_usesFile = true;
                done(QList<Machine>{});
            }
            break;
        default: done(std::unexpected(Failure::Locked));
        }
    });
    job->start();
}

void WalletVault::save(const QList<Machine> &machines, const Saved &done)
{
    if (m_usesFile) {
        m_file.save(machines, done);
        return;
    }
    QKeychain::Job *job;
    if (machines.isEmpty()) {
        job = new QKeychain::DeletePasswordJob(m_service, this);
    } else {
        auto *write = new QKeychain::WritePasswordJob(m_service, this);
        write->setBinaryData(Machine::encode(machines));
        job = write;
    }
    job->setKey(account);
    connect(job, &QKeychain::Job::finished, this, [this, job, done, isEmpty = machines.isEmpty()] {
        const bool saved = job->error() == QKeychain::NoError || (isEmpty && job->error() == QKeychain::EntryNotFound);
        if (saved)
            setUsed(!isEmpty);
        done(saved);
    });
    job->start();
}
