#include <QGuiApplication>
#include <QQuickStyle>
#include "Runtime.h"
int main(int argc,char**argv){QGuiApplication app(argc,argv);QQuickStyle::setStyle("Basic");Runtime r;if(!r.load(false))return 2;return app.exec();}
