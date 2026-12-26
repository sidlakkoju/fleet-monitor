#include "fleetmodel.h"

#include "palette.h"
#include "poller.h"

#include <QHostInfo>
#include <QTimeZone>
#include <algorithm>

namespace {

double now() { return double(QDateTime::currentMSecsSinceEpoch()) / 1000; }

bool isOneOf(const QStringList &hosts, const QString &host)
{
    return hosts.contains(host) || (host.endsWith(".ts.net") && hosts.contains(host.section(u'.', 0, 0)));
}

QUrlQuery rangeQuery(const QString &range)
{
    QUrlQuery query;
    if (!range.isEmpty()) {
        query.addQueryItem("range", range);
        query.addQueryItem("tz", QString::fromLatin1(QTimeZone::systemTimeZoneId()));
    }
    return query;
}

}

FleetModel::FleetModel(Vault *vault, AppSettings *settings, Source *remote, Source *local, const Machine &localMachine, const QStringList &localHosts,
                       QObject *parent)
    : QObject(parent), m_vault(vault), m_settings(settings), m_remote(remote), m_localSource(local), m_hosts(localHosts),
      m_makeExchange([] { return new PairingExchange; })
{
    if (local) {
        m_local = new MachineState(localMachine, this);
        connect(m_local, &MachineState::changed, this, &FleetModel::statusChanged);
        m_showsLocal = true;
    }
    connect(&m_history, &HistoryStore::changed, this, &FleetModel::historyChanged);
    connect(&m_ai, &AIUsageStore::changed, this, &FleetModel::touchAI);
    connect(&m_tokens, &TokenStore::changed, this, &FleetModel::touchAI);
    connect(this, &FleetModel::devicesChanged, this, &FleetModel::touchAI);
    connect(this, &FleetModel::devicesChanged, this, &FleetModel::historyChanged);
    connect(settings, &AppSettings::changed, this, [this] {
        emit historyChanged();
        touchAI();
        syncLoads();
    });
    connect(&m_historyTimer, &QTimer::timeout, this, &FleetModel::loadHistory);
    connect(&m_aiTimer, &QTimer::timeout, this, &FleetModel::loadAI);
    m_scanTimer.setSingleShot(true);
    connect(&m_scanTimer, &QTimer::timeout, this, &FleetModel::loadTokens);
}

FleetModel::~FleetModel()
{
    closeStream();
    stopPolling();
}

void FleetModel::load()
{
    if (m_isLoaded || m_isLoading)
        return;
    m_isLoading = true;
    QTimer::singleShot(4000, this, [this] {
        if (m_isLoading)
            setNotice(QStringLiteral("Unlock the wallet to read the saved machines."));
    });
    m_vault->load([this](const std::expected<QList<Machine>, Vault::Failure> &loaded) {
        m_isLoading = false;
        if (loaded) {
            m_isLoaded = true;
            setNotice({});
            adopt(*loaded);
        } else if (loaded.error() == Vault::Failure::Locked) {
            setNotice(QStringLiteral("Unlock the wallet to read the saved machines."));
        } else {
            m_isLoaded = true;
            setNotice(QStringLiteral("The saved machines could not be read. Add them again."));
        }
    });
}

void FleetModel::retryVault()
{
    load();
}

QList<MachineState *> FleetModel::devices() const
{
    return m_showsLocal ? QList<MachineState *>{m_local} + m_machines : m_machines;
}

QList<QObject *> FleetModel::deviceObjects() const
{
    const auto list = devices();
    return {list.begin(), list.end()};
}

QList<QObject *> FleetModel::machineObjects() const
{
    return {m_machines.begin(), m_machines.end()};
}

MachineState *FleetModel::state(const QString &id) const
{
    if (m_local && id == Machine::localID)
        return m_local;
    const auto it = std::ranges::find_if(m_machines, [&](MachineState *s) { return s->id() == id; });
    return it == m_machines.end() ? nullptr : *it;
}

QString FleetModel::page() const
{
    if (m_place == "ai")
        return m_place;
    if (m_wantsEnergy && canShowEnergy())
        return QStringLiteral("energy");
    return m_place == "all" ? QStringLiteral("overview") : QStringLiteral("detail");
}

bool FleetModel::nothingAnswers() const
{
    return !m_machines.isEmpty() && std::ranges::all_of(m_machines, [](MachineState *s) { return s->problem().isUnreachable(); });
}

void FleetModel::setPlace(const QString &place, bool energy)
{
    const QString next = place == "ai" || state(place) ? place : QStringLiteral("all");
    if (next == m_place && energy == m_wantsEnergy)
        return;
    m_place = next;
    m_wantsEnergy = energy;
    emit placeChanged();
    sync();
}

void FleetModel::go(const QString &place)
{
    setPlace(place, m_wantsEnergy);
}

void FleetModel::openEnergy(const QString &machine)
{
    setPlace(machine, true);
}

void FleetModel::setShowsEnergy(bool shows)
{
    setPlace(m_place == "ai" ? QStringLiteral("all") : m_place, shows);
}

void FleetModel::setNotice(const QString &notice)
{
    if (notice == m_vaultNotice)
        return;
    m_vaultNotice = notice;
    emit noticeChanged();
}

void FleetModel::setSheet(const QString &sheet, const QVariantMap &info)
{
    stopTest();
    if (m_pairing && sheet != "pair") {
        m_pairing->cancel();
        m_pairing->deleteLater();
        m_pairing = nullptr;
    }
    m_sheet = sheet;
    m_sheetInfo = info;
    emit sheetChanged();
}

void FleetModel::showSheet(const QString &sheet, const QString &machine)
{
    setSheet(sheet, {{"machine", machine}});
}

void FleetModel::closeSheet()
{
    setSheet({});
}

void FleetModel::openLink(const QString &text)
{
    emit attentionWanted();
    if (m_pairing && m_pairing->state() == Pairing::Phase::Working)
        return;
    if (const QString problem = readLink(text); !problem.isEmpty())
        setSheet("badLink", {{"text", problem}});
}

QString FleetModel::readLink(const QString &text)
{
    const auto found = findSetupLink(text);
    if (!found)
        return found.error();
    const MachineAddress address = std::visit([](const auto &link) { return link.address; }, *found);
    const auto known = std::ranges::find_if(m_machines, [&](MachineState *s) { return s->machine().address == address; });
    const QVariantMap info{{"existing", known == m_machines.end() ? QString() : (*known)->name()}};

    if (const auto *link = std::get_if<MachineLink>(&*found)) {
        m_link = *link;
        QVariantMap details = info;
        details["name"] = link->name;
        details["address"] = link->address.fullText();
        setSheet("link", details);
        return {};
    }

    const PairingLink link = std::get<PairingLink>(*found);
    setSheet({});
    const auto isReady = [this] {
        load();
        return m_isLoaded;
    };
    const auto save = [this, link](const PairingReply &reply, const std::function<void(bool)> &done) {
        const auto saved = std::ranges::find_if(m_machines, [&](MachineState *s) { return s->machine().address == link.address; });
        Machine machine{Machine::newID(), link.displayName(), link.address, reply.token};
        if (saved != m_machines.end()) {
            machine = (*saved)->machine();
            machine.token = reply.token;
        } else if (!reply.name.isEmpty() && reply.name.startsWith(link.name)) {
            machine.name = reply.name.left(Machine::maxNameLength);
        }
        put(machine, [this, done](bool ok) {
            done(ok);
            if (ok) {
                setSheet({});
                setPlace("all", false);
            }
        });
    };
    m_pairing = new Pairing(link, m_makeExchange(), isReady, save, this);
    setSheet("pair", info);
    return {};
}

void FleetModel::acceptLink()
{
    if (m_sheet != "link")
        return;
    const auto known = std::ranges::find_if(m_machines, [&](MachineState *s) { return s->machine().address == m_link.address; });
    const QString id = known == m_machines.end() ? Machine::newID() : (*known)->id();
    put({id, m_link.name, m_link.address, m_link.token}, [this](bool saved) {
        m_link = {};
        if (saved) {
            setSheet({});
            setPlace("all", false);
        } else {
            setSheet("badLink", {{"text", QStringLiteral("The change could not be saved.")}});
        }
    });
}

void FleetModel::put(const Machine &machine, const std::function<void(bool)> &done)
{
    change([machine](QList<Machine> list) {
        const auto it = std::ranges::find_if(list, [&](const Machine &m) { return m.id == machine.id; });
        if (it == list.end())
            list.append(machine);
        else
            *it = machine;
        return list;
    }, done);
}

void FleetModel::remove(const QString &id)
{
    change([id](QList<Machine> list) {
        list.removeIf([&](const Machine &m) { return m.id == id; });
        return list;
    }, {});
}

void FleetModel::move(const QString &id, int by)
{
    change([id, by](QList<Machine> list) {
        const auto it = std::ranges::find_if(list, [&](const Machine &m) { return m.id == id; });
        if (it != list.end()) {
            const qsizetype from = it - list.begin();
            list.move(from, std::clamp<qsizetype>(from + by, 0, list.size() - 1));
        }
        return list;
    }, {});
}

void FleetModel::change(const Change &change, const std::function<void(bool)> &done)
{
    if (!m_isLoaded) {
        if (done)
            done(false);
        return;
    }
    m_changes.enqueue({change, done});
    runNextChange();
}

void FleetModel::runNextChange()
{
    if (m_isSaving || m_changes.isEmpty())
        return;
    m_isSaving = true;
    const Pending pending = m_changes.dequeue();
    QList<Machine> before;
    for (MachineState *state : std::as_const(m_machines))
        before.append(state->machine());
    const QList<Machine> after = pending.change(before);
    m_vault->save(after, [this, after, pending](bool saved) {
        m_isSaving = false;
        setNotice(saved ? QString() : QStringLiteral("The change could not be saved to the wallet."));
        if (saved)
            adopt(after);
        if (pending.done)
            pending.done(saved);
        runNextChange();
    });
}

void FleetModel::adopt(const QList<Machine> &machines)
{
    QList<MachineState *> old = std::exchange(m_machines, {});
    for (const Machine &machine : machines) {
        const auto it = std::ranges::find_if(old, [&](MachineState *s) { return s->id() == machine.id; });
        if (it == old.end()) {
            auto *state = new MachineState(machine, this);
            connect(state, &MachineState::changed, this, &FleetModel::statusChanged);
            m_machines.append(state);
        } else {
            if ((*it)->machine() != machine)
                (*it)->setMachine(machine);
            m_machines.append(*it);
            old.erase(it);
        }
    }
    updateLocal();
    checkNames();
    if (m_place != "all" && m_place != "ai" && (!state(m_place) || (m_place == Machine::localID && !m_showsLocal)))
        setPlace("all", m_wantsEnergy);
    emit devicesChanged();
    emit placeChanged();
    emit statusChanged();
    for (MachineState *state : std::as_const(old))
        state->deleteLater();
    restart();
}

bool FleetModel::isHere(const Machine &machine) const
{
    const QString host = machine.address.host;
    return m_localSource && (machine.isLocal() || isOneOf(m_hosts, host) || m_sameNames.contains(host));
}

void FleetModel::touchAI()
{
    ++m_aiRevision;
    emit aiChanged();
}

void FleetModel::updateLocal()
{
    if (!m_local)
        return;
    if (m_findHosts)
        m_hosts = m_findHosts();
    const bool shows = std::ranges::none_of(m_machines, [&](MachineState *s) { return isHere(s->machine()); });
    if (shows == m_showsLocal)
        return;
    m_showsLocal = shows;
    if (!shows && m_place == Machine::localID)
        setPlace("all", m_wantsEnergy);
    emit devicesChanged();
    emit placeChanged();
}

void FleetModel::checkNames()
{
    if (!m_local)
        return;
    for (MachineState *state : std::as_const(m_machines)) {
        const QString host = state->machine().address.host;
        if (host.at(0).isDigit() || isOneOf(m_hosts, host) || m_sameNames.contains(host))
            continue;
        QHostInfo::lookupHost(host, this, [this, host](const QHostInfo &info) {
            const bool isHere = std::ranges::any_of(info.addresses(), [&](const QHostAddress &a) { return m_hosts.contains(a.toString()); });
            if (!isHere || m_sameNames.contains(host))
                return;
            m_sameNames.append(host);
            updateLocal();
            restart();
        });
    }
}

ActivityPlan FleetModel::plan() const
{
    if (!m_windowIsVisible && !m_panelIsVisible)
        return {};
    return {true, m_windowIsVisible && page() == "detail" ? m_place : QString()};
}

void FleetModel::setWindowIsVisible(bool isVisible)
{
    if (isVisible == m_windowIsVisible)
        return;
    m_windowIsVisible = isVisible;
    emit activityChanged();
    if (isVisible) {
        load();
        updateLocal();
    }
    sync();
}

void FleetModel::setPanelIsVisible(bool isVisible)
{
    if (isVisible == m_panelIsVisible)
        return;
    m_panelIsVisible = isVisible;
    emit activityChanged();
    if (isVisible) {
        load();
        updateLocal();
    }
    sync();
}

void FleetModel::sync()
{
    const ActivityPlan next = plan(), last = m_running;
    if (next != last) {
        if (last.polls && !next.polls)
            stopPolling();
        if (!last.streams.isEmpty() && last.streams != next.streams)
            closeStream();
        m_running = next;
        if (next.polls && !last.polls)
            startPolling();
        if (!next.streams.isEmpty() && next.streams != last.streams)
            openStream(next.streams);
    }
    syncLoads();
}

void FleetModel::restart()
{
    closeStream();
    stopPolling();
    m_running = {};
    sync();
}

void FleetModel::startPolling()
{
    m_polling = new QObject(this);
    for (MachineState *state : devices()) {
        state->resume();
        new Poller(pollInterval, [this, state](QObject *context, const Poller::Done &done) {
            if (m_running.streams == state->id()) {
                done(true);
                return;
            }
            source(state->machine())->get(state->machine(), "/v1/snapshot", {}, context, [this, state, done](const auto &answer) {
                const auto sample = answer.and_then([](const QJsonObject &json) { return Sample::decode(json); });
                if (m_running.streams != state->id()) {
                    if (sample)
                        state->receive(*sample);
                    else
                        state->fail(sample.error());
                }
                done(sample.has_value());
            });
        }, m_polling);
    }
}

void FleetModel::stopPolling()
{
    if (!m_polling)
        return;
    delete std::exchange(m_polling, nullptr);
    m_remote->rest();
}

void FleetModel::openStream(const QString &id)
{
    MachineState *state = this->state(id);
    if (!state)
        return;
    state->resume();
    m_stream = source(state->machine())->stream(state->machine(), streamInterval, this);
    connect(m_stream, &LiveStream::received, state, &MachineState::receive);
    connect(m_stream, &LiveStream::dropped, state, &MachineState::fail);
}

void FleetModel::closeStream()
{
    delete std::exchange(m_stream, nullptr);
}

void FleetModel::syncLoads()
{
    QString machines;
    for (MachineState *state : devices())
        machines += state->id() + state->machine().address.fullText() + u' ';

    const QString historyKey = m_windowIsVisible && !historyRange().isEmpty() ? machines + page() + m_place + u' ' + historyRange() : QString();
    if (historyKey != m_historyKey) {
        m_historyKey = historyKey;
        m_historyTimer.stop();
        delete std::exchange(m_historyLoad, nullptr);
        if (!historyKey.isEmpty()) {
            m_historyTimer.start(reloadInterval);
            loadHistory();
        }
    }

    const bool isActive = m_windowIsVisible || m_panelIsVisible;
    const QString range = m_windowIsVisible && page() == "ai" ? m_settings->aiRange() : QStringLiteral("latest");
    const QString aiKey = isActive ? machines + range : QString();
    if (aiKey != m_aiKey) {
        m_aiKey = aiKey;
        m_aiTimer.stop();
        m_scanTimer.stop();
        delete std::exchange(m_aiLoad, nullptr);
        if (!aiKey.isEmpty()) {
            m_aiTimer.start(reloadInterval);
            loadAI();
        }
    }
}

QString FleetModel::historyRange() const
{
    const QString page = this->page();
    return page == "energy" ? m_settings->energyRange() : page == "detail" ? m_settings->loadRange() : QString();
}

void FleetModel::reload()
{
    m_historyKey.clear();
    m_aiKey.clear();
    syncLoads();
}

void FleetModel::loadHistory()
{
    delete std::exchange(m_historyLoad, new QObject(this));
    const QString range = historyRange();
    for (MachineState *state : m_place == "all" ? devices() : QList<MachineState *>{current()}) {
        source(state->machine())->get(state->machine(), "/v1/history", rangeQuery(range), m_historyLoad,
                                      [this, id = state->id(), range](const auto &answer) { m_history.put(id, range, answer); });
    }
}

void FleetModel::loadAI()
{
    delete std::exchange(m_aiLoad, new QObject(this));
    const QString range = m_windowIsVisible && page() == "ai" ? m_settings->aiRange() : QString();
    for (MachineState *state : devices()) {
        source(state->machine())->get(state->machine(), "/v1/ai", rangeQuery(range), m_aiLoad,
                                      [this, id = state->id(), range](const auto &answer) { m_ai.put(id, range, answer); });
    }
    loadTokens();
}

void FleetModel::loadTokens()
{
    m_scanTimer.stop();
    if (!m_aiLoad || !m_windowIsVisible || page() != "ai")
        return;
    const QString range = m_settings->aiRange();
    for (MachineState *state : devices()) {
        source(state->machine())->get(state->machine(), "/v1/tokens", rangeQuery(range), m_aiLoad, [this, id = state->id(), range](const auto &answer) {
            m_tokens.put(id, range, answer);
            if (m_tokens.isScanning(devices(), range) && !m_scanTimer.isActive())
                m_scanTimer.start(scanInterval);
        });
    }
}

QVariantMap FleetModel::energyPage(double price) const
{
    if (page() != "energy")
        return {};
    const bool isSingle = m_place != "all";
    return m_history.page(isSingle ? QList<MachineState *>{current()} : devices(), isSingle, m_settings->energyRange(), price, now());
}

QVariantMap FleetModel::loadPage() const
{
    if (page() != "detail")
        return {{"state", "loading"}};
    return m_history.load(current(), m_settings->loadRange());
}

QVariantList FleetModel::aiRows() const
{
    return m_ai.rows(devices(), now());
}

QVariantMap FleetModel::aiPage() const
{
    const QString range = m_settings->aiRange();
    QVariantMap page = m_ai.page(devices(), range, now());
    const QVariantMap tokens = m_tokens.page(devices(), range);
    const QVariantList counted = tokens["providers"].toList();
    QVariantList panels;
    const auto panelOf = [&](const QString &provider) {
        const auto it = std::ranges::find_if(panels, [&](const QVariant &p) { return p.toMap()["id"] == provider; });
        return it == panels.end() ? qsizetype(-1) : it - panels.begin();
    };
    for (const QVariant &item : page["accounts"].toList()) {
        const QVariantMap account = item.toMap();
        const QString provider = account["provider"].toString();
        const qsizetype at = panelOf(provider);
        QVariantMap panel = at < 0 ? QVariantMap{{"id", provider}, {"name", account["name"].toString().toLower()}, {"color", account["color"]}} : panels[at].toMap();
        panel["accounts"] = panel["accounts"].toList() + QVariantList{item};
        if (at < 0)
            panels.append(panel);
        else
            panels[at] = panel;
    }
    for (const QVariant &item : std::as_const(counted)) {
        const QVariantMap tokens = item.toMap();
        const qsizetype at = panelOf(tokens["id"].toString());
        QVariantMap panel = at < 0 ? QVariantMap{{"id", tokens["id"]}, {"name", tokens["name"].toString().toLower()}, {"color", tokens["color"]}, {"accounts", QVariantList()}}
                                   : panels[at].toMap();
        panel["tokens"] = tokens;
        if (at < 0)
            panels.append(panel);
        else
            panels[at] = panel;
    }
    std::ranges::stable_sort(panels, {}, [](const QVariant &p) { return Palette::providerRank(p.toMap()["id"].toString()); });
    if (page["state"] == "empty")
        page["state"] = !panels.isEmpty() ? "ready" : tokens["isLoading"].toBool() ? "loading" : "empty";
    if (!panels.isEmpty())
        page["missing"] = page["missing"].toStringList() + tokens["missing"].toStringList();
    page["panels"] = panels;
    page["tokens"] = tokens;
    page["range"] = range;
    return page;
}

QString FleetModel::addressProblem(const QString &address) const
{
    const auto parsed = MachineAddress::parse(address);
    return parsed ? QString() : MachineAddress::text(parsed.error());
}

QVariantMap FleetModel::formValues(const QString &id) const
{
    const MachineState *state = this->state(id);
    if (!state || state->isLocal())
        return {{"name", ""}, {"address", ""}, {"token", ""}};
    return {{"name", state->name()}, {"address", state->machine().address.text()}, {"token", state->machine().token}};
}

std::expected<Machine, QString> FleetModel::draft(const QString &id, const QString &name, const QString &address, const QString &token) const
{
    const auto parsed = MachineAddress::parse(address);
    if (!parsed)
        return std::unexpected(MachineAddress::text(parsed.error()));
    if (!Machine::isValidToken(token))
        return std::unexpected(QStringLiteral("A token has no spaces or special letters."));
    const QString clean = Machine::cleanName(name).left(Machine::maxNameLength);
    return Machine{id.isEmpty() ? Machine::newID() : id, clean.isEmpty() ? parsed->host : clean, *parsed, token};
}

void FleetModel::saveForm(const QString &id, const QString &name, const QString &address, const QString &token)
{
    const auto machine = draft(id, name, address, token);
    if (!machine) {
        emit formSaved(false);
        return;
    }
    put(*machine, [this](bool saved) { emit formSaved(saved); });
}

void FleetModel::testForm(const QString &address, const QString &token)
{
    stopTest();
    const auto machine = draft({}, {}, address, token);
    if (!machine)
        return;
    m_test = new QObject(this);
    m_remote->get(*machine, "/v1/snapshot", {}, m_test, [this](const auto &answer) {
        const auto sample = answer.and_then([](const QJsonObject &json) { return Sample::decode(json); });
        if (sample) {
            const QVariantMap host = sample->data["host"].toMap();
            emit formTested(true, QStringLiteral("Connected to %1, %2.").arg(host["name"].toString(), host["osName"].toString()));
        } else {
            emit formTested(false, sample.error().title() + ". " + sample.error().text());
        }
    });
}

void FleetModel::stopTest()
{
    delete std::exchange(m_test, nullptr);
}
