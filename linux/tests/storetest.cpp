#include "aiusage.h"
#include "historystore.h"
#include "palette.h"
#include "tokenusage.h"

#include <QJsonArray>
#include <QTest>

namespace {

constexpr double now = 1'000'000;

QJsonObject bucket(double t, double end, double watts, double cpuWh)
{
    return {{"t", t}, {"end", end}, {"secs", end - t}, {"cpu", 10}, {"cpuMax", 20}, {"mem", 30}, {"gpu", 5},
            {"power", QJsonObject{{"secs", end - t}, {"watts", watts}, {"peak", watts * 2}, {"wh", QJsonObject{{"cpu", cpuWh}, {"rest", cpuWh}}}}}};
}

QJsonObject history()
{
    return {{"v", 1}, {"start", now - 7200}, {"end", now}, {"since", now - 7200}, {"now", QJsonObject{{"watts", 50}}},
            {"parts", QJsonArray{QJsonObject{{"id", "cpu"}, {"name", "CPU"}, {"measured", true}, {"source", "RAPL"}},
                                 QJsonObject{{"id", "rest"}, {"name", "Rest"}, {"measured", false}, {"source", "guess"}}}},
            {"total", bucket(now - 7200, now, 100, 100)},
            {"series", QJsonArray{bucket(now - 7200, now - 3600, 90, 45), bucket(now - 3600, now, 110, 55)}},
            {"bars", QJsonArray{bucket(now - 7200, now - 3600, 90, 45), bucket(now - 3600, now, 110, 55)}}};
}

QJsonObject account(const QString &id, const QString &provider, double readAt, const QJsonArray &windows)
{
    return {{"id", id}, {"provider", provider}, {"name", provider == "claude" ? "Claude" : "Codex"}, {"plan", "Max"}, {"readAt", readAt}, {"windows", windows}};
}

QJsonObject window(const QString &id, const QString &name, double used, double resetsAt, const QJsonArray &points = {})
{
    return {{"id", id}, {"name", name}, {"used", used}, {"resetsAt", resetsAt}, {"points", points}};
}

QJsonObject usage(const QJsonArray &accounts)
{
    return {{"v", 1}, {"enabled", true}, {"accounts", accounts}, {"start", now - 86400}, {"end", now}, {"step", 600}};
}

QJsonObject counts(double input, double cacheRead, double cacheWrite, double output)
{
    return {{"input", input}, {"cacheRead", cacheRead}, {"cacheWrite", cacheWrite}, {"output", output}};
}

QJsonObject bar(double t, double tokens)
{
    QJsonObject bar = counts(tokens, 0, 0, 0);
    bar["t"] = t;
    bar["end"] = t + 3600;
    return bar;
}

QJsonObject provider(const QString &id, const QString &name, const QJsonObject &total, const QJsonArray &models, const QJsonArray &bars)
{
    return {{"id", id}, {"name", name}, {"total", total}, {"models", models}, {"bars", bars}};
}

QJsonObject model(const QString &name, double tokens) { return {{"name", name}, {"tokens", tokens}}; }

}

class StoreTest : public QObject {
    Q_OBJECT

    MachineState *box = nullptr, *mac = nullptr;

private slots:
    void init()
    {
        box = new MachineState({"box", "Box", {"box"}, "t"}, this);
        mac = new MachineState({"mac", "Mac", {"mac"}, "t"}, this);
    }

    void energyOfOne()
    {
        HistoryStore store;
        QCOMPARE(store.page({box}, true, "day", 0.3, now)["state"].toString(), "loading");
        store.put("box", "day", history());
        const QVariantMap page = store.page({box}, true, "day", 0.3, now);
        QCOMPARE(page["state"].toString(), "ready");
        QCOMPARE(page["wh"].toDouble(), 200);
        QCOMPARE(page["energy"].toList().size(), 2);
        QCOMPARE(page["energy"].toList()[1].toMap()["isEstimate"].toBool(), true);
        QVERIFY(!page.contains("usage"));
        QVERIFY(page["parts"].toList().size() == 2);
    }

    void energyOfAll()
    {
        HistoryStore store;
        store.put("box", "day", history());
        store.put("mac", "day", std::unexpected(AgentProblem{AgentProblem::Refused, {}}));
        const QVariantMap page = store.page({box, mac}, false, "day", 0.3, now);
        QCOMPARE(page["wh"].toDouble(), 200);
        QVERIFY(page["problems"].toList()[0].toString().contains("missing from the totals"));
        QCOMPARE(page["links"].toList()[0].toMap()["detail"].toString(), "200 Wh · $0.06");
        store.put("mac", "day", QJsonObject{{"start", 1}});
        QVERIFY(store.page({mac}, true, "day", 0.3, now)["state"] == "failed");
    }

    void loadOverTime()
    {
        HistoryStore store;
        QCOMPARE(store.load(box, "day")["state"].toString(), "loading");
        store.put("box", "day", history());
        const QVariantMap page = store.load(box, "day");
        QCOMPARE(page["state"].toString(), "ready");
        QCOMPARE(page["tracks"].toList().size(), 3);
        QCOMPARE(page["tracks"].toList()[2].toMap()["name"].toString(), "Memory");
        QCOMPARE(store.load(box, "week")["state"].toString(), "loading");
    }

    void limitsShowWhatIsLeft()
    {
        AIUsageStore store;
        store.put("box", {}, usage({account("a", "codex", now - 60, {window("w", "Weekly", 100, now + 600000)}),
                                    account("b", "claude", now - 60, {window("h", "5-hour", 38, now + 82140), window("o", "Weekly Opus", 10, 0),
                                                                      window("x", "Old", 50, now - 5)})}));
        QVERIFY(store.hasAccounts({box}));
        const QVariantList rows = store.rows({box}, now);
        QCOMPARE(rows.size(), 4);
        const QVariantMap first = rows[0].toMap(), last = rows[3].toMap();
        QCOMPARE(first["label"].toString().trimmed(), "claude 5-hour");
        QCOMPARE(first["percent"].toDouble(), 62);
        QCOMPARE(first["number"].toString(), "    62%");
        QCOMPARE(first["detail"].toString().trimmed(), "22h 49m");
        QCOMPARE(first["color"].value<QColor>(), Palette::ramp(0.38));
        QVERIFY(std::isnan(rows[2].toMap()["percent"].toDouble()));
        QCOMPARE(last["number"].toString(), "used up");
        QCOMPARE(last["percent"].toDouble(), 0);
        QCOMPARE(last["color"].value<QColor>(), Palette::ramp(1));
    }

    void sharedAccountIsMerged()
    {
        AIUsageStore store;
        const double t = now - 1200;
        store.put("box", "day", usage({account("a", "claude", now - 500, {window("h", "5-hour", 40, now + 60, {QJsonArray{t, 30}, QJsonArray{t + 600, 40}})})}));
        store.put("mac", "day", usage({account("a", "claude", now - 60, {window("h", "5-hour", 45, now + 60, {QJsonArray{t, 35}, QJsonArray{t + 1200, 1}})})}));
        const QVariantMap page = store.page({box, mac}, "day", now);
        QCOMPARE(page["accounts"].toList().size(), 1);
        const QVariantMap merged = page["accounts"].toList()[0].toMap();
        QCOMPARE(merged["windows"].toList()[0].toMap()["leftText"].toString(), "55% left");
        QCOMPARE(merged["start"].toDouble(), t);
        const QVariantMap track = merged["tracks"].toList()[0].toMap();
        QCOMPARE(track["points"].toList()[0].toList()[2].toDouble(), 65);
        QCOMPARE(track["average"].toDouble(), 99);
        QCOMPARE(track["color"].value<QColor>(), QColor("#D97757"));
        QVERIFY(merged["source"].toString().endsWith("from Box and Mac"));
    }

    void limitLineColors()
    {
        QCOMPARE(Palette::window("codex", 0), QColor("#19B38A"));
        QCOMPARE(Palette::window("codex", 1), QColor("#E6EBF0"));
        QCOMPARE(Palette::window("codex", 2), QColor("#9CA6B3"));
        QCOMPARE(Palette::provider("grok"), QColor("#8F85F5"));
        QCOMPARE(Palette::provider("new"), QColor("#9CA6B3"));
    }

    void tokensAreAddedUp()
    {
        TokenStore store;
        const auto answer = [](const QJsonArray &providers, bool scanning) {
            return QJsonObject{{"v", 1}, {"enabled", true}, {"scanning", scanning}, {"start", now - 86400}, {"end", now}, {"providers", providers}};
        };
        QVERIFY(store.page({box, mac}, "day")["isLoading"].toBool());
        store.put("box", "day", answer({provider("codex", "Codex", counts(500, 0, 0, 0), {model("gpt", 500)}, {bar(0, 500)}),
                                        provider("claude", "Claude", counts(100, 800, 50, 50), {model("opus", 900), model("haiku", 60), model("fable", 40)},
                                                 {bar(0, 400), bar(3600, 600)})}, false));
        store.put("mac", "day", answer({provider("claude", "Claude", counts(500, 0, 0, 0), {model("sonnet", 450), model("haiku", 50)}, {bar(3600, 500)}),
                                        provider("grok", "Grok Build", counts(0, 0, 0, 0), {}, {})}, true));
        const QVariantMap page = store.page({box, mac}, "day");
        QCOMPARE(page["totalText"].toString(), "2K");
        QVERIFY(page["isScanning"].toBool() && !page["isLoading"].toBool());
        const QVariantList providers = page["providers"].toList();
        QCOMPARE(providers.size(), 2);
        const QVariantMap claude = providers[0].toMap();
        QCOMPARE(claude["tokensText"].toString(), "1.5K");
        QCOMPARE(claude["share"].toString(), "75%");
        const QVariantList points = claude["track"].toMap()["points"].toList();
        QCOMPARE(points.size(), 2);
        QCOMPARE(points[1].toList()[2].toDouble(), 1100);
        QStringList names;
        for (const QVariant &item : claude["models"].toList())
            names.append(item.toMap()["name"].toString());
        QCOMPARE(names, (QStringList{"opus", "sonnet", "haiku"}));
        QCOMPARE(page["kinds"].toList()[0].toMap()["name"].toString(), "cached input");
        QCOMPARE(page["kinds"].toList()[0].toMap()["value"].toString(), "800");
        QCOMPARE(page["barKinds"].toMap()["3600"].toList()[1].toMap()["value"].toString(), "1.1K");
        store.put("mac", "day", QJsonObject{{"v", 1}});
        QCOMPARE(store.page({box, mac}, "day")["missing"].toStringList().size(), 1);
    }
};

QTEST_GUILESS_MAIN(StoreTest)
#include "storetest.moc"
