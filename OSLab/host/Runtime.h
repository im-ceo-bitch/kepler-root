#pragma once
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include "Simulation.h"
#include "IdentityEngine.h"
class Runtime final {
public:
 Simulation sim;
 IdentityEngine identity;
 QQmlApplicationEngine engine;
 QQuickWindow *window=nullptr;
 bool load(bool embedded) {
  auto *ctx=engine.rootContext();
  ctx->setContextProperty("identityLab",&identity);
  QObject::connect(&identity,&IdentityEngine::changed,&sim,[this]{sim.setSovereign(identity.profile().value("mode").toString()=="sovereign" || identity.state()!="ready");});
  sim.setSovereign(true);
  ctx->setContextProperty("monitor",&sim);ctx->setContextProperty("deviceApi",&sim);ctx->setContextProperty("localServices",&sim);
  ctx->setContextProperty("frameBenchmark",false);ctx->setContextProperty("spyderDeviceFullscreen",false);
  ctx->setContextProperty("labSimulation",true);ctx->setContextProperty("labEmbedded",embedded);
  engine.load(QUrl(QStringLiteral("qrc:/spyderlab/SpyderLab/experience/shell/FoundationMain.qml")));
  if(engine.rootObjects().isEmpty())return false;
  window=qobject_cast<QQuickWindow*>(engine.rootObjects().first());return window!=nullptr;
 }
};
