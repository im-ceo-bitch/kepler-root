#include <QGuiApplication>
#include <QQuickStyle>
#include <QDebug>
#include "Runtime.h"
int main(int argc,char**argv){QGuiApplication app(argc,argv);QQuickStyle::setStyle("Basic");Runtime r;if(!r.load(false)){qCritical().noquote()<<r.startupError;return 2;}return app.exec();}
