#pragma once
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include "Simulation.h"
class Runtime final {
public:
 Simulation sim;
 QQmlApplicationEngine engine;
 QQuickWindow *window=nullptr;
 bool load(bool embedded) {
  auto *ctx=engine.rootContext();
  ctx->setContextProperty("monitor",&sim);ctx->setContextProperty("deviceApi",&sim);ctx->setContextProperty("localServices",&sim);
  ctx->setContextProperty("frameBenchmark",false);ctx->setContextProperty("spyderDeviceFullscreen",false);
  ctx->setContextProperty("labSimulation",true);ctx->setContextProperty("labEmbedded",embedded);
  engine.load(QUrl(QStringLiteral("qrc:/spyderlab/SpyderLab/experience/shell/FoundationMain.qml")));
  if(engine.rootObjects().isEmpty())return false;
  window=qobject_cast<QQuickWindow*>(engine.rootObjects().first());return window!=nullptr;
 }
};
