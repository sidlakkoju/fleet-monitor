#include "appimage.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QSaveFile>
#include <QStandardPaths>
#include <cstdio>

namespace {

const QString id = QStringLiteral("com.sidlakkoju.fleety");

QString data() { return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation); }
QString target() { return data() + "/fleety/Fleety.AppImage"; }

bool write(const QString &path, const QByteArray &content)
{
    QDir().mkpath(QFileInfo(path).path());
    QSaveFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(content) == content.size() && file.commit();
}

QByteArray read(const QString &path)
{
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

}

bool AppImage::canInstall()
{
    const QString source = qEnvironmentVariable("APPIMAGE");
    return !source.isEmpty() && QFileInfo(source).canonicalFilePath() != QFileInfo(target()).canonicalFilePath();
}

QString AppImage::install()
{
    const QString share = QCoreApplication::applicationDirPath() + "/../share";
    QDir().mkpath(QFileInfo(target()).path());
    const QString fresh = target() + ".new";
    QFile::remove(fresh);
    if (!QFile::copy(qEnvironmentVariable("APPIMAGE"), fresh))
        return QStringLiteral("Fleety could not be copied to ") + target();
    QFile::setPermissions(fresh, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner | QFile::ReadGroup | QFile::ExeGroup | QFile::ReadOther | QFile::ExeOther);
    if (std::rename(QFile::encodeName(fresh).constData(), QFile::encodeName(target()).constData()) != 0)
        return QStringLiteral("Fleety could not be copied to ") + target();

    QByteArray entry = read(share + "/applications/" + id + ".desktop");
    entry.replace("Exec=fleety %u", "Exec=\"" + target().toUtf8() + "\" %u");
    const QString icons = "/icons/hicolor/scalable/apps/" + id + ".svg";
    if (entry.isEmpty() || !write(data() + icons, read(share + icons)) || !write(data() + "/applications/" + id + ".desktop", entry))
        return QStringLiteral("The menu entry could not be written.");
    QProcess::startDetached("update-desktop-database", {"-q", data() + "/applications"});
    for (const char *scheme : {"fleety", "fleetmonitor"})
        QProcess::startDetached("xdg-mime", {"default", id + ".desktop", QStringLiteral("x-scheme-handler/") + scheme});
    qputenv("APPIMAGE", QFile::encodeName(target()));
    return {};
}
