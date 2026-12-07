#pragma once
#include <QObject>
#include <QJsonObject>
#include <QJsonArray>
#include <QVariantMap>
#include <QNetworkAccessManager>
#include <QPointer>
#include <QNetworkReply>
#include <QUrl>
#include <QTimer>
#include <functional>
class IdentityEngine final : public QObject {
 Q_OBJECT
 Q_PROPERTY(QString state READ state NOTIFY changed)
 Q_PROPERTY(QString message READ message NOTIFY changed)
 Q_PROPERTY(QString phrase READ phrase NOTIFY changed)
 Q_PROPERTY(QVariantMap profile READ profile NOTIFY changed)
 Q_PROPERTY(bool busy READ busy NOTIFY changed)
 QString state_,message_,phrase_;
 QJsonObject public_;
 bool busy_=false;
 quint64 epoch_=0;
 QNetworkAccessManager net_;
 QPointer<QNetworkReply> reply_;
 QUrl origin_;
 QByteArray token_;
 QJsonObject network_,snapshot_;
 QJsonArray evidence_;
 qint64 evidenceBytes_=0, evidenceStart_=0, evidenceEnd_=0;
 static QJsonObject call(QJsonObject in,QString &error);
 bool load(QJsonObject &record);
 bool save(const QJsonObject &record,bool create);
 bool showProfile(const QJsonObject &record);
 void setError(const QString &message);
 void stopNetwork();
 bool begin(const QString &origin,const QString &network,const QString &token);
 using Done=std::function<void(QJsonObject)>;
 void request(const QString &path,const QJsonObject &body,int expected,Done done);
 void nextEvidence();
 void postPrepared(const QJsonObject &prepared);
public:
 explicit IdentityEngine(QObject *parent=nullptr);
 ~IdentityEngine() override;
 QString state() const{return state_;} QString message()const{return message_;} QString phrase()const{return phrase_;}
 QVariantMap profile()const{return public_.toVariantMap();} bool busy()const{return busy_;}
 Q_INVOKABLE void generate();
 Q_INVOKABLE void cancelPhrase();
 Q_INVOKABLE void enroll(const QString &entered,const QString &mode,bool restore);
 Q_INVOKABLE void unlock();
 Q_INVOKABLE void lock();
 Q_INVOKABLE void setSecurityMode(const QString &mode);
 Q_INVOKABLE QString pairingTemplate(const QString &device,const QString &role);
 Q_INVOKABLE void approvePairing(const QString &origin,const QString &network,const QString &token,const QString &request,const QString &confirmedDevice);
 Q_INVOKABLE void revokeDevice(const QString &origin,const QString &network,const QString &token,const QString &device);
 Q_INVOKABLE void migrate(const QString &phrase);
 Q_INVOKABLE void syncIdentity(const QString &origin,const QString &network,const QString &token);
 Q_INVOKABLE void submitIdentity(const QString &origin,const QString &network,const QString &token,const QString &phrase,bool recover);
signals: void changed();
};
