#pragma once
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QFile>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QFont>
#include <QQmlError>
#include <QStringList>
#include "Simulation.h"
#include "IdentityEngine.h"
class Runtime final {
public:
 Simulation sim;
 IdentityEngine identity;
 QQmlApplicationEngine engine;
 QQuickWindow *window=nullptr;
 QString startupError;
 bool load(bool embedded) {
  auto *ctx=engine.rootContext();
  ctx->setContextProperty("identityLab",&identity);
  QObject::connect(&identity,&IdentityEngine::changed,&sim,[this]{sim.setSovereign(identity.profile().value("mode").toString()=="sovereign" || identity.state()!="ready");});
  sim.setSovereign(true);
  ctx->setContextProperty("monitor",&sim);ctx->setContextProperty("deviceApi",&sim);ctx->setContextProperty("localServices",&sim);
  ctx->setContextProperty("frameBenchmark",false);ctx->setContextProperty("spyderDeviceFullscreen",false);
  ctx->setContextProperty("labSimulation",true);ctx->setContextProperty("labEmbedded",embedded);
  const QString entry=QStringLiteral("qrc:/spyderlab/SpyderLab/experience/shell/FoundationMain.qml");
  if(!QFile::exists(QStringLiteral(":/spyderlab/SpyderLab/experience/shell/FoundationMain.qml"))) {
   startupError=QStringLiteral("LAB-02: FoundationMain.qml is missing from embedded resources.");
   return false;
  }
  // Register exactly the same font resources on each target. Do not mutate the host Root UI font.
  const QString fontRoot=QStringLiteral(":/spyderlab/SpyderLab/experience/fonts/");
  static const int inter=QFontDatabase::addApplicationFont(fontRoot+QStringLiteral("InterVariable.ttf"));
  static const int cupertino=QFontDatabase::addApplicationFont(fontRoot+QStringLiteral("CupertinoIcons.ttf"));
  if(inter<0 || cupertino<0){startupError=QStringLiteral("LAB-06: typography resources could not be loaded.");return false;}
  ctx->setContextProperty("spyderFontFamily",QFontDatabase::applicationFontFamilies(inter).value(0));
  ctx->setContextProperty("spyderIconFamily",QFontDatabase::applicationFontFamilies(cupertino).value(0));
  engine.addImportPath(QStringLiteral("qrc:/spyderlab"));
  // Capture creation diagnostics only; never retain live Identity/seed input.
  QStringList errors;
  const auto connection=QObject::connect(&engine,&QQmlApplicationEngine::warnings,&engine,[&errors](const QList<QQmlError>& warnings){
   for(const auto &warning:warnings)errors.append(warning.toString());
  });
  engine.load(QUrl(entry));
  QObject::disconnect(connection);
  if(engine.rootObjects().isEmpty()) {
   startupError=QStringLiteral("LAB-03: Foundation QML could not be loaded.\n")+errors.join(QLatin1Char('\n'));
   return false;
  }
  window=qobject_cast<QQuickWindow*>(engine.rootObjects().first());
  if(!window)startupError=QStringLiteral("LAB-04: Foundation root is not a QQuickWindow.");
  return window!=nullptr;
 }
};
