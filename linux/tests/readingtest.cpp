#include "processorder.h"
#include "sample.h"
#include "timeseries.h"
#include "units.h"
#include "vault.h"

#include <QJsonArray>
#include <QTemporaryDir>
#include <QTest>

namespace {

QJsonObject basic()
{
    return QJsonDocument::fromJson(R"({"v":1,"ts":1000000,"detail":false,
        "host":{"name":"box","os":"linux","osName":"Arch","kernel":"7","uptime":60},
        "cpu":{"total":20,"cores":[10,30],"load":[1,1,1]},
        "mem":{"total":1000,"used":400,"available":600,"cached":100,"swapTotal":0,"swapUsed":0},
        "disks":[{"mount":"/data","device":"sdb","fs":"ext4","total":2000,"used":1000,"free":1000},{"mount":"/","device":"sda","fs":"btrfs","total":1000,"used":700,"free":300}],
        "diskIO":[{"device":"a","read":5,"write":7},{"device":"b","read":1,"write":2}],
        "net":[{"name":"docker0","rx":99,"tx":99,"rxTotal":9,"txTotal":9,"virtual":true},{"name":"wlan0","rx":1,"tx":2,"rxTotal":1,"txTotal":1},
               {"name":"eth0","rx":10,"tx":20,"rxTotal":50,"txTotal":1}]})").object();
}

QVariantMap process(int pid, const QString &name, double cpu, double mem)
{
    return {{"pid", pid}, {"name", name}, {"user", "me"}, {"cpu", cpu}, {"mem", mem}};
}

}

class ReadingTest : public QObject {
    Q_OBJECT

private slots:
    void units()
    {
        QCOMPARE(Units::percent(7.4), "  7%");
        QCOMPARE(Units::percent(std::nan("")), "  –%");
        QCOMPARE(Units::bytes(1536).trimmed(), "1.50 KiB");
        QCOMPARE(Units::bytes(1023).trimmed(), "1.00 KiB");
        QCOMPARE(Units::watts(84.21).trimmed(), "84.2 W");
        QCOMPARE(Units::energy(1240.5), "1.24 kWh");
        QCOMPARE(Units::energy(96.2), "96 Wh");
        QCOMPARE(Units::money(0.372), "$0.37");
        QCOMPARE(Units::money(0.001), "<$0.01");
        QCOMPARE(Units::share(2810, 3326), "84%");
        QCOMPARE(Units::share(0, 5), "0%");
        QCOMPARE(Units::share(0.001, 5), "<1%");
        QCOMPARE(Units::share(0, 0), "–");
        QCOMPARE(Units::price(0.3), "0.30");
        QCOMPARE(Units::price(0.1234), "0.1234");
        QCOMPARE(Units::parsePrice("0,25"), 0.25);
        QCOMPARE(Units::parsePrice("-1"), -1);
        QCOMPARE(Units::parsePrice("x"), -1);
        QCOMPARE(Units::duration(90000), "1d 1h");
        QCOMPARE(Units::duration(82140), "22h 49m");
        QCOMPARE(Units::duration(59), "0m");
    }

    void tokenCounts()
    {
        const QList<std::pair<double, QString>> cases{{0, "0"}, {950, "950"}, {999.6, "1K"}, {12300, "12.3K"}, {12000, "12K"}, {4560000, "4.56M"},
                                                      {4500000, "4.5M"}, {1.24e9, "1.24B"}, {100e6, "100M"}, {999.6e6, "1B"}, {99.96e3, "100K"}};
        for (const auto &[count, text] : cases)
            QCOMPARE(Units::tokens(count), text);
    }

    void derivedValues()
    {
        const auto sample = Sample::decode(basic());
        QVERIFY(sample);
        QCOMPARE(sample->time, 1000);
        QCOMPARE(sample->number("mem", "usedPercent"), 40);
        QCOMPARE(sample->number("mem", "swapPercent"), 0);
        QCOMPARE(sample->number("mainDisk", "usedPercent"), 70);
        QCOMPARE(sample->data["netDown"].toDouble(), 11);
        QCOMPARE(sample->data["netUp"].toDouble(), 22);
        QCOMPARE(sample->data["diskRead"].toDouble(), 6);
        QCOMPARE(sample->data["physicalNet"].toList()[0].toMap()["name"].toString(), "eth0");
        QCOMPARE(sample->data["virtualNet"].toList().size(), 1);
    }

    void unreadableSamples()
    {
        QCOMPARE(int(Sample::decode(QByteArray("hello")).error().kind), int(AgentProblem::Agent));
        QJsonObject json = basic();
        json["v"] = 2;
        QVERIFY(Sample::decode(json).error().text().contains("protocol 2"));
        for (const char *key : {"host", "cpu", "mem"}) {
            json = basic();
            json.remove(QLatin1String(key));
            QVERIFY2(!Sample::decode(json), key);
        }
    }

    void warnings()
    {
        QVERIFY(Sample::decode(basic())->data["warnings"].toList().isEmpty());
        QJsonObject json = basic();
        json["cpu"] = QJsonObject{{"total", 99}, {"cores", QJsonArray{99, 99}}, {"load", QJsonArray{5, 1, 1}}};
        json["mem"] = QJsonObject{{"total", 1000}, {"used", 920}, {"available", 80}, {"cached", 0}, {"swapTotal", 0}, {"swapUsed", 0}};
        json["battery"] = QJsonObject{{"percent", 9}, {"state", "discharging"}};
        const QVariantList found = Sample::decode(json)->data["warnings"].toList();
        QCOMPARE(found.size(), 3);
        QCOMPARE(found[0].toMap()["isCritical"].toBool(), true);
        QCOMPARE(found[0].toMap()["text"].toString(), "High load: 5.00 on 2 cores");
        QCOMPARE(found[1].toMap()["text"].toString(), "Low battery: 9%");
        QCOMPARE(found[2].toMap()["isCritical"].toBool(), false);
    }

    void series()
    {
        TimeSeries s;
        s.append(1, 100);
        s.append(5, 103);
        s.append(9, 103);
        QCOMPARE(s.points.size(), 2);
        QCOMPARE(s.peak(), 5);
        const auto columns = s.columns(5);
        QVERIFY(!columns[0]);
        QCOMPARE(columns[1].value(), 1);
        QCOMPARE(columns[3].value(), 1);
        QCOMPARE(columns[4].value(), 5);
        s.append(2, 50);
        QCOMPARE(s.points.size(), 1);
    }

    void liveWatts()
    {
        LiveHistory history;
        QJsonObject json = basic();
        json["energy"] = QJsonObject{{"watts", 84.2}, {"todayWh", 1240.5}};
        history.record(*Sample::decode(json));
        QCOMPARE(history["watts"].latest(), 84.2);
        QCOMPARE(history["cpu"].latest(), 20);
    }

    void processes()
    {
        ProcessOrder order;
        order.update({process(1, "low", 1, 900), process(2, "Firefox", 50, 100)}, "cpu", 10);
        QCOMPARE(order.rows()[0].toMap()["pid"].toInt(), 2);
        order.update({process(1, "low", 1, 900), process(2, "Firefox", 50, 100)}, "memory", 11);
        QCOMPARE(order.rows()[0].toMap()["pid"].toInt(), 1);
        QCOMPARE(order.filtered("fire").size(), 1);
        QCOMPARE(order.filtered("nothing").size(), 0);
    }

    void fileVault()
    {
        QTemporaryDir folder;
        const QString path = folder.path() + "/fleety/machines.json";
        FileVault vault(path);
        const QList<Machine> machines{{"id", "box", *MachineAddress::parse("box"), "secret"}};
        bool saved = false;
        vault.save(machines, [&](bool ok) { saved = ok; });
        QVERIFY(saved);
        QCOMPARE(QFile::permissions(path) & (QFile::ReadGroup | QFile::WriteGroup | QFile::ReadOther | QFile::WriteOther), QFile::Permissions());
        QCOMPARE(QFile::permissions(folder.path() + "/fleety") & (QFile::ReadGroup | QFile::ExeGroup | QFile::ReadOther | QFile::ExeOther), QFile::Permissions());
        vault.load([&](const auto &loaded) { QVERIFY(loaded && *loaded == machines); });
        vault.save({}, [&](bool ok) { saved = ok; });
        QVERIFY(saved && !QFile::exists(path));
        QFile file(path);
        QVERIFY(file.open(QFile::WriteOnly) && file.write("broken") > 0);
        file.close();
        vault.load([](const auto &loaded) { QVERIFY(!loaded); });
    }
};

QTEST_GUILESS_MAIN(ReadingTest)
#include "readingtest.moc"
