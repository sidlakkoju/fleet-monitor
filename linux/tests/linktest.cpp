#include "links.h"

#include <QTest>

namespace {

const QString good = "fleety://pair?host=100.101.102.103&port=9977&code=abcdefgh23456789&name=desktop";

template<typename T>
QString problemOf(const std::expected<T, QString> &result)
{
    return result ? QStringLiteral("accepted") : result.error();
}

}

class LinkTest : public QObject {
    Q_OBJECT

private slots:
    void addresses_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("full");
        QTest::newRow("ip") << "100.64.0.1" << "100.64.0.1:9977";
        QTest::newRow("spaces") << " 100.127.255.254:80 " << "100.127.255.254:80";
        QTest::newRow("case") << "DeskTop" << "desktop:9977";
        QTest::newRow("dns") << "mac.tail1234.ts.net." << "mac.tail1234.ts.net:9977";
    }
    void addresses()
    {
        QFETCH(QString, text);
        QFETCH(QString, full);
        const auto address = MachineAddress::parse(text);
        QVERIFY(address);
        QCOMPARE(address->fullText(), full);
    }

    void badAddresses_data()
    {
        using enum MachineAddress::Problem;
        QTest::addColumn<QString>("text");
        QTest::addColumn<int>("problem");
        const QList<std::pair<QString, MachineAddress::Problem>> cases{
            {"", Empty}, {"100.63.0.1", NotTailnet}, {"100.128.0.1", NotTailnet}, {"192.168.1.4", NotTailnet}, {"100.64.0", Malformed},
            {"100.64.0.256", Malformed}, {"100.064.0.1", Malformed}, {"a b", Malformed}, {"a..ts.net", Malformed}, {"-a", Malformed},
            {"ts.net", NotTailnet}, {"evilts.net", NotTailnet}, {"box:", BadPort}, {"box:x", BadPort}, {"fd7a::1", Malformed},
        };
        for (const auto &[text, problem] : cases)
            QTest::newRow(qPrintable("'" + text + "'")) << text << int(problem);
    }
    void badAddresses()
    {
        QFETCH(QString, text);
        QFETCH(int, problem);
        const auto address = MachineAddress::parse(text);
        QVERIFY(!address);
        QCOMPARE(int(address.error()), problem);
    }

    void urls()
    {
        QCOMPARE(MachineAddress::parse("box:81")->url("ws", "/v1/stream", QUrlQuery("detail=1")).toString(), "ws://box:81/v1/stream?detail=1");
    }

    void pairingLinks()
    {
        const auto link = PairingLink::parse(good);
        QVERIFY(link);
        QCOMPARE(link->name, "desktop");
        QCOMPARE(link->address.fullText(), "100.101.102.103:9977");
        QCOMPARE(link->code, "abcdefgh23456789");
        const auto bare = PairingLink::parse("Fleety://pair/?host=desktop&code=a&later=1&later=2");
        QVERIFY(bare);
        QCOMPARE(bare->name, "");
        QCOMPARE(bare->displayName(), "desktop");
        QCOMPARE(PairingLink::parse("fleety://pair?host=box&code=a&name=a%0A%E2%80%AEb")->name, "ab");
        QVERIFY(PairingLink::parse("fleety://pair?host=box&code=" + QString(64, 'a')));
        QVERIFY(!PairingLink::parse("fleety://pair?host=box&code=" + QString(65, 'a')));
        QVERIFY(!PairingLink::parse(good + "&x=" + QString(3000, 'a')));
    }

    void badPairingLinks_data()
    {
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("part");
        const QList<std::pair<QString, QString>> cases{
            {"fleetmonitor://pair?host=box&code=a", "not a complete"}, {"fleety://add?host=box&token=a", "not a complete"},
            {"fleety://pair/x?host=box&code=a", "not a complete"}, {"fleety://me@pair?host=box&code=a", "not a complete"},
            {"fleety://pair:80?host=box&code=a", "not a complete"}, {"fleety://pair?host=box&code=a#x", "not a complete"},
            {"fleety://pair", "no host"}, {"fleety://pair?host=&code=a", "no host"}, {"fleety://pair?host=box&code=", "no code"},
            {"fleety://pair?host=box&host=box&code=a", "more than one host"}, {"fleety://pair?host=box&code=a&code=b", "more than one code"},
            {"fleety://pair?host=box&code=a&port=1&port=1", "more than one port"}, {"fleety://pair?host=box&code=ABC", "characters"},
            {"fleety://pair?host=box&code=a%20b", "characters"}, {"fleety://pair?host=box&code=%C3%A9", "characters"},
            {"fleety://pair?host=box&code=a&port=0", "address"}, {"fleety://pair?host=box&code=a&port=65536", "address"},
            {"fleety://pair?host=evil.com&code=a", "address"}, {"fleety://pair?host=192.168.1.1&code=a", "address"},
            {"fleety://pair?host=box.ts.net.evil.com&code=a", "address"}, {"fleety://pair?host=evil.com%2F.ts.net&code=a", "address"},
            {"fleety://pair?host=evil.com%23box.ts.net&code=a", "address"}, {"fleety://pair?host=me%40box&code=a", "address"},
            {"fleety://pair?host=box%3A80&code=a", "address"}, {"fleety://pair?host=1681291326&code=a", "address"},
            {"fleety://pair?host=box&code=a&name=" + QString(41, 'n'), "too long"},
        };
        for (const auto &[text, part] : cases)
            QTest::newRow(qPrintable(text)) << text << part;
    }
    void badPairingLinks()
    {
        QFETCH(QString, text);
        QFETCH(QString, part);
        const QString problem = problemOf(PairingLink::parse(text));
        QVERIFY2(problem.contains(part), qPrintable(problem));
    }

    void machineLinks()
    {
        const auto link = MachineLink::parse("fleetmonitor://add?name=Living%20room&host=box.tail1234.ts.net&port=1234&token=abc-DEF_123");
        QVERIFY(link);
        QCOMPARE(link->name, "Living room");
        QCOMPARE(link->address.port, 1234);
        QCOMPARE(link->token, "abc-DEF_123");
        for (const char *bad : {"https://add?host=box&token=t", "fleetmonitor://remove?host=box&token=t", "fleetmonitor://add?host=box",
                                "fleetmonitor://add?host=box&host=evil&token=t", "fleetmonitor://add?host=box&token=a%0Ab",
                                "fleetmonitor://add?host=box&token=t&port=+80", "fleetmonitor://add?host=8.8.8.8&token=t"})
            QVERIFY2(!MachineLink::parse(bad), bad);
    }

    void messyText()
    {
        const auto swapped = [](const QString &from, const QString &to) { return QString(good).replace(from, to); };
        const QStringList texts{good, "  \n" + good + "\n\n", "\"" + good + "\"", "“" + good + "”", "`" + good + "`", "```\n" + good + "\n```",
                                "<" + good + ">", good + ".", "(" + good + ").", "**" + good + "**", "Here is your code: " + good,
                                "Here is your code:\n" + good + "\nIt works once, for 10 minutes.", good + "\nThanks", good + " and\nagain " + good,
                                "[" + good + "](" + good + ")", swapped("fleety", "FLEETY"), swapped("&", "&amp;"), swapped("&", u"\u200B&"_qs),
                                swapped("&", "\n&"), swapped("&", "&\r\n"), swapped("&", " &"), swapped("&", "&\n> "), swapped("?host", "?\nhost"),
                                swapped("code", "co\nde"), swapped("defgh", "de\n  fgh")};
        const SetupLink wanted = *PairingLink::parse(good);
        for (const QString &text : texts) {
            const auto found = findSetupLink(text);
            QVERIFY2(found && *found == wanted, qPrintable(text + "\n" + problemOf(found)));
        }
        const QString bare = "fleety://pair?host=box&code=abcdefgh23456789";
        for (const QString &text : {QString("fleety://pair?host=box&code=abcdef\ngh23456789"), bare + "\nthanks", bare + "\n\nbye"})
            QVERIFY2(findSetupLink(text) == SetupLink(*PairingLink::parse(bare)), qPrintable(text));
    }

    void unusableText()
    {
        const QString other = QString(good).replace("abc", "xyz");
        QVERIFY(problemOf(findSetupLink("hello")).startsWith("There is no setup code"));
        QVERIFY(problemOf(findSetupLink("It starts with fleety:// they say")).startsWith("There is no setup code"));
        QVERIFY(problemOf(findSetupLink(good + "\n" + other)).startsWith("There are several"));
        QVERIFY(problemOf(findSetupLink(good + other)).startsWith("There are several"));
        QVERIFY(problemOf(findSetupLink("code: fleety://pair?host=box")).contains("no code"));
        QVERIFY(problemOf(findSetupLink(good + QString(" a").repeated(10000))).contains("too long"));
        QVERIFY(looksLikeSetupLink(good) && looksLikeSetupLink("FleetMonitor://add") && !looksLikeSetupLink("--help"));
    }
};

QTEST_GUILESS_MAIN(LinkTest)
#include "linktest.moc"
