#include <QGuiApplication>
#include <QQuickStyle>
#include <QDebug>
#include <QRegularExpression>
#include <QTimer>
#include "Runtime.h"
int main(int argc,char**argv) {
    QGuiApplication app(argc,argv);
    QQuickStyle::setStyle("Basic");
    QStringList failures;
    Runtime r;
    const bool smoke=app.arguments().contains("--release-smoke");
    if(smoke) {
        QObject::connect(&r.engine,&QQmlEngine::warnings,&app,[&failures](const QList<QQmlError>& warnings) {
            static const QRegularExpression critical(QStringLiteral("unavailable|is not a type|Invalid property|read-only property|Cannot assign|Unable to assign|Required property|ReferenceError|TypeError|SyntaxError|Cannot create|is not a function"),QRegularExpression::CaseInsensitiveOption);
            for(const auto &warning:warnings) if(critical.match(warning.description()).hasMatch()) failures.append(warning.toString());
        });
    }
    if(!r.load(false)){qCritical().noquote()<<r.startupError;return 2;}
    if(!smoke) return app.exec();
    QTimer poll;
    QObject::connect(&poll,&QTimer::timeout,&app,[&] {
        const auto error=r.window->property("releaseSmokeError").toString();
        if(!failures.isEmpty() || !error.isEmpty()) {qCritical().noquote()<<error<<failures.join('\n');app.exit(3);}
        else if(r.window->property("releaseSmokePassed").toBool()){qInfo()<<"QML release smoke passed: lock, home, settings, system, four panels, identity";app.exit(0);}
    });
    poll.start(100);
    QTimer::singleShot(25000,&app,[&]{qCritical()<<"QML release smoke timed out";app.exit(4);});
    return app.exec();
}
