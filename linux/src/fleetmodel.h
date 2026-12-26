#pragma once

#include "aiusage.h"
#include "historystore.h"
#include "machinestate.h"
#include "pairing.h"
#include "settings.h"
#include "source.h"
#include "tokenusage.h"
#include "vault.h"

#include <QObject>
#include <QPointer>
#include <QQueue>

struct ActivityPlan {
    bool polls = false;
    QString streams;
    bool operator==(const ActivityPlan &) const = default;
};

class FleetModel : public QObject {
    Q_OBJECT
    Q_PROPERTY(QList<QObject *> devices READ deviceObjects NOTIFY devicesChanged)
    Q_PROPERTY(QList<QObject *> machines READ machineObjects NOTIFY devicesChanged)
    Q_PROPERTY(QString place READ place NOTIFY placeChanged)
    Q_PROPERTY(QString page READ page NOTIFY placeChanged)
    Q_PROPERTY(bool showsEnergy READ showsEnergy WRITE setShowsEnergy NOTIFY placeChanged)
    Q_PROPERTY(bool canShowEnergy READ canShowEnergy NOTIFY placeChanged)
    Q_PROPERTY(MachineState *current READ current NOTIFY placeChanged)
    Q_PROPERTY(QString sheet READ sheet NOTIFY sheetChanged)
    Q_PROPERTY(QVariantMap sheetInfo READ sheetInfo NOTIFY sheetChanged)
    Q_PROPERTY(Pairing *pairing READ pairing NOTIFY sheetChanged)
    Q_PROPERTY(QString vaultNotice READ vaultNotice NOTIFY noticeChanged)
    Q_PROPERTY(bool nothingAnswers READ nothingAnswers NOTIFY statusChanged)
    Q_PROPERTY(bool windowIsVisible READ windowIsVisible WRITE setWindowIsVisible NOTIFY activityChanged)
    Q_PROPERTY(bool panelIsVisible READ panelIsVisible WRITE setPanelIsVisible NOTIFY activityChanged)
    Q_PROPERTY(bool hasAIAccounts READ hasAIAccounts NOTIFY aiChanged)
    Q_PROPERTY(int historyRevision READ historyRevision NOTIFY historyChanged)
    Q_PROPERTY(int aiRevision READ aiRevision NOTIFY aiChanged)

public:
    using MakeExchange = std::function<PairingExchange *()>;

    static constexpr int pollInterval = 3000;
    static constexpr int streamInterval = 1000;
    static constexpr int reloadInterval = 60000;
    static constexpr int scanInterval = 5000;

    FleetModel(Vault *vault, AppSettings *settings, Source *remote, Source *local, const Machine &localMachine, const QStringList &localHosts,
               QObject *parent = nullptr);
    ~FleetModel() override;

    void load();
    void reload();
    void setExchange(const MakeExchange &make) { m_makeExchange = make; }
    void setHosts(const std::function<QStringList()> &hosts) { m_findHosts = hosts; }

    QList<MachineState *> devices() const;
    const QList<MachineState *> &machines() const { return m_machines; }
    MachineState *state(const QString &id) const;
    bool showsLocal() const { return m_showsLocal; }

    QList<QObject *> deviceObjects() const;
    QList<QObject *> machineObjects() const;
    QString place() const { return m_place; }
    QString page() const;
    bool showsEnergy() const { return page() == "energy"; }
    bool canShowEnergy() const { return m_place != "ai" && !devices().isEmpty(); }
    MachineState *current() const { return state(m_place); }
    QString sheet() const { return m_sheet; }
    QVariantMap sheetInfo() const { return m_sheetInfo; }
    Pairing *pairing() const { return m_pairing; }
    QString vaultNotice() const { return m_vaultNotice; }
    bool nothingAnswers() const;
    bool windowIsVisible() const { return m_windowIsVisible; }
    bool panelIsVisible() const { return m_panelIsVisible; }
    bool hasAIAccounts() const { return m_ai.hasAccounts(devices()); }
    int historyRevision() const { return m_history.revision(); }
    int aiRevision() const { return m_aiRevision; }

    void setShowsEnergy(bool shows);
    void setWindowIsVisible(bool isVisible);
    void setPanelIsVisible(bool isVisible);

    ActivityPlan plan() const;
    const ActivityPlan &running() const { return m_running; }

    void put(const Machine &machine, const std::function<void(bool)> &done);

    Q_INVOKABLE void go(const QString &place);
    Q_INVOKABLE void openEnergy(const QString &machine);
    Q_INVOKABLE void showSheet(const QString &sheet, const QString &machine = {});
    Q_INVOKABLE void closeSheet();
    Q_INVOKABLE void openLink(const QString &text);
    Q_INVOKABLE QString readLink(const QString &text);
    Q_INVOKABLE void acceptLink();
    Q_INVOKABLE void remove(const QString &id);
    Q_INVOKABLE void move(const QString &id, int by);
    Q_INVOKABLE void retryVault();

    Q_INVOKABLE QString addressProblem(const QString &address) const;
    Q_INVOKABLE bool isValidToken(const QString &token) const { return Machine::isValidToken(token); }
    Q_INVOKABLE QVariantMap formValues(const QString &id) const;
    Q_INVOKABLE void saveForm(const QString &id, const QString &name, const QString &address, const QString &token);
    Q_INVOKABLE void testForm(const QString &address, const QString &token);
    Q_INVOKABLE void stopTest();

    Q_INVOKABLE QVariantMap energyPage(double price) const;
    Q_INVOKABLE QVariantMap loadPage() const;
    Q_INVOKABLE QVariantList aiRows() const;
    Q_INVOKABLE QVariantMap aiPage() const;

signals:
    void devicesChanged();
    void placeChanged();
    void sheetChanged();
    void noticeChanged();
    void statusChanged();
    void activityChanged();
    void historyChanged();
    void aiChanged();
    void formSaved(bool saved);
    void formTested(bool passed, const QString &text);
    void attentionWanted();

private:
    using Change = std::function<QList<Machine>(QList<Machine>)>;

    void change(const Change &change, const std::function<void(bool)> &done);
    void runNextChange();
    void adopt(const QList<Machine> &machines);
    void setNotice(const QString &notice);
    void setSheet(const QString &sheet, const QVariantMap &info = {});
    void updateLocal();
    void checkNames();
    void setPlace(const QString &place, bool energy);
    std::expected<Machine, QString> draft(const QString &id, const QString &name, const QString &address, const QString &token) const;

    Source *source(const Machine &machine) const { return isHere(machine) ? m_localSource : m_remote; }
    void sync();
    void restart();
    void startPolling();
    void stopPolling();
    void openStream(const QString &id);
    void closeStream();
    void syncLoads();
    void loadHistory();
    void loadAI();
    void loadTokens();
    QString historyRange() const;
    bool isHere(const Machine &machine) const;
    void touchAI();

    Vault *m_vault;
    AppSettings *m_settings;
    Source *m_remote;
    Source *m_localSource;
    MachineState *m_local = nullptr;
    QStringList m_hosts;
    QStringList m_sameNames;
    std::function<QStringList()> m_findHosts;
    MakeExchange m_makeExchange;
    QList<MachineState *> m_machines;
    bool m_showsLocal = false;
    bool m_isLoaded = false;
    bool m_isLoading = false;
    QString m_vaultNotice;

    struct Pending {
        Change change;
        std::function<void(bool)> done;
    };
    QQueue<Pending> m_changes;
    bool m_isSaving = false;

    QString m_place = QStringLiteral("all");
    bool m_wantsEnergy = false;
    QString m_sheet;
    QVariantMap m_sheetInfo;
    QPointer<Pairing> m_pairing;
    MachineLink m_link;
    bool m_windowIsVisible = false;
    bool m_panelIsVisible = false;

    ActivityPlan m_running;
    QObject *m_polling = nullptr;
    LiveStream *m_stream = nullptr;
    QObject *m_test = nullptr;

    HistoryStore m_history;
    AIUsageStore m_ai;
    TokenStore m_tokens;
    int m_aiRevision = 0;
    QString m_historyKey;
    QString m_aiKey;
    QObject *m_historyLoad = nullptr;
    QObject *m_aiLoad = nullptr;
    QTimer m_historyTimer;
    QTimer m_aiTimer;
    QTimer m_scanTimer;
};
