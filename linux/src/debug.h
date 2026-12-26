#pragma once

#include "fleetmodel.h"

class QQmlApplicationEngine;

namespace Debug {

Vault *vault(QObject *parent);
void apply(FleetModel *model, QQmlApplicationEngine *engine);

}
