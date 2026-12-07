#include "IdentityEngine.h"
#include "IdentityStorage.h"
#include <QJsonDocument>
#include <QJsonParseError>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QSslSocket>
#include <QRandomGenerator>
#include <QGuiApplication>
#include <QByteArray>
#include <QVariantMap>
#include <cstring>
#include <utility>
extern "C" char *spyder_identity_call(const unsigned char *,size_t);
extern "C" void spyder_identity_free(char *);
namespace {
void wipe(QByteArray &v){if(!v.isEmpty()){volatile char *p=v.data();for(qsizetype i=0;i<v.size();++i)p[i]=0;}v.clear();}
void wipe(QString &v){if(!v.isEmpty())v.fill(QChar(0));v.clear();}
bool hex64(const QString &v){static const QRegularExpression re(QStringLiteral("\\A[0-9a-f]{64}\\z"));return re.match(v).hasMatch();}
QString initialState(){switch(IdentityStorage::state()){case IdentityStorage::State::Missing:return "new";case IdentityStorage::State::Present:return "locked";default:return "unavailable";}}
}
IdentityEngine::IdentityEngine(QObject *parent):QObject(parent),state_(initialState()){
 // Do not lock on mere Inactive: native Keychain authentication can temporarily make the app inactive.
 connect(qGuiApp,&QGuiApplication::applicationStateChanged,this,[this](Qt::ApplicationState s){if(s==Qt::ApplicationSuspended||s==Qt::ApplicationHidden)lock();});
}
IdentityEngine::~IdentityEngine(){stopNetwork();wipe(phrase_);}
QJsonObject IdentityEngine::call(QJsonObject in,QString &error){
 QByteArray b=QJsonDocument(in).toJson(QJsonDocument::Compact);char *out=spyder_identity_call(reinterpret_cast<const unsigned char*>(b.constData()),size_t(b.size()));wipe(b);
 if(!out){error="Identity engine unavailable";return {};}
 QJsonParseError p;QByteArray data(out);spyder_identity_free(out);auto o=QJsonDocument::fromJson(data,&p).object();wipe(data);
 if(p.error!=QJsonParseError::NoError||o.value("ok").toBool()!=true){error=o.value("error").toString("Invalid identity engine response");return {};}
 return o.value("data").toObject();
}
void IdentityEngine::setError(const QString &m){stopNetwork();message_=m;emit changed();}
void IdentityEngine::stopNetwork(){++epoch_;if(reply_){auto *r=reply_.data();reply_.clear();r->abort();r->deleteLater();}busy_=false;wipe(token_);origin_.clear();network_=QJsonObject();snapshot_=QJsonObject();evidence_=QJsonArray();evidenceBytes_=0;}
bool IdentityEngine::load(QJsonObject &r){QByteArray b;QString e;if(!IdentityStorage::read(b,e)){setError(e);return false;}QJsonParseError p;r=QJsonDocument::fromJson(b,&p).object();wipe(b);if(p.error!=QJsonParseError::NoError||r.isEmpty()){setError("Invalid protected record");return false;}return true;}
bool IdentityEngine::save(const QJsonObject &r,bool create){QByteArray b=QJsonDocument(r).toJson(QJsonDocument::Compact);QString e;bool ok=create?IdentityStorage::insert(b,e):IdentityStorage::update(b,e);wipe(b);if(!ok)setError(e);return ok;}
bool IdentityEngine::showProfile(const QJsonObject &r){QString e;auto p=call({{"op","inspect"},{"record",r}},e);if(!e.isEmpty()){setError(e);return false;}public_=p;state_="ready";emit changed();return true;}
void IdentityEngine::generate(){if(state_!="new"||busy_)return;QString e;auto p=call({{"op","generate"}},e);if(!e.isEmpty()){setError(e);return;}wipe(phrase_);phrase_=p.value("phrase").toString();message_="Write all 24 words offline. Never use real wallet words in this lab.";emit changed();}
void IdentityEngine::cancelPhrase(){wipe(phrase_);if(state_=="new")message_.clear();emit changed();}
void IdentityEngine::enroll(const QString &entered,const QString &mode,bool restore){
 if(state_!="new"||busy_)return; if(IdentityStorage::state()!=IdentityStorage::State::Missing){setError("Protected storage is not empty or unavailable");return;}
 if(!restore&&(phrase_.isEmpty()||entered.simplified().toLower()!=phrase_)){setError("Recovery phrase confirmation does not match");return;}
 if(restore&&!phrase_.isEmpty()){setError("Cancel the generated phrase first");return;}
 QString e;auto r=call({{"op","enroll"},{"phrase",entered},{"mode",mode}},e);
 if(!e.isEmpty()){setError(e);return;}if(!save(r,true))return;wipe(phrase_);
 message_="Local identity created. No blockchain registration yet.";showProfile(r);
}
void IdentityEngine::unlock(){if(state_!="locked"||busy_)return;QJsonObject r;if(!load(r))return;if(r.value("version").toInt()==1){message_="Legacy identity: enter your test recovery phrase to migrate. No financial operation is available.";showProfile(r);return;}QString e;QByteArray n(32,0);for(int i=0;i<32;i+=4){quint32 x=QRandomGenerator::system()->generate();std::memcpy(n.data()+i,&x,4);}auto c=call({{"op","challenge"},{"record",r},{"nonce",QString::fromLatin1(n.toHex())}},e);wipe(n);if(!e.isEmpty()||c.isEmpty()){setError(e.isEmpty()?"Device proof failed":e);return;}message_="Protected identity unlocked locally";showProfile(r);}
void IdentityEngine::lock(){stopNetwork();wipe(phrase_);public_=QJsonObject();state_=initialState();message_.clear();emit changed();}
void IdentityEngine::setSecurityMode(const QString &mode){if(state_!="ready"||mode==public_.value("mode").toString())return;if(busy_){if(mode!="sovereign")return;stopNetwork();}QJsonObject r;if(!load(r))return;QString e;auto n=call({{"op","switch"},{"record",r},{"mode",mode}},e);if(!e.isEmpty()){setError(e);return;}stopNetwork();if(!save(n,false))return;message_=mode=="sovereign"?"Lab network blocked. iOS hardware isolation is not available.":"Standard policy enabled. External access requires explicit action.";showProfile(n);}
void IdentityEngine::migrate(const QString &phrase){if(state_!="ready"||busy_||!public_.value("legacy").toBool())return;QJsonObject r;if(!load(r))return;QString e;auto n=call({{"op","migrate"},{"record",r},{"phrase",phrase}},e);if(!e.isEmpty()){setError(e);return;}if(!save(n,false))return;message_="Migrated locally. Old financial anchor is not an identity registration.";showProfile(n);}
bool IdentityEngine::begin(const QString &origin,const QString &network,const QString &token){
 if(state_!="ready"||busy_)return false;
 if(public_.value("legacy").toBool()||public_.value("mode").toString()!="standard"){setError("Network denied: Standard and migrated identity required");return false;}
 QUrl u(origin.trimmed(),QUrl::StrictMode);QString host=u.host().toLower();
 if(!u.isValid()||u.scheme()!="https"||host.isEmpty()||!u.userInfo().isEmpty()||u.hasQuery()||u.hasFragment()||(!u.path().isEmpty()&&u.path()!="/")||(!token.isEmpty()&&!hex64(token))||!QSslSocket::supportsSsl()||network.size()>16384){setError("Trusted HTTPS gateway and independently obtained network.json required");return false;}
 QJsonParseError pe;auto n=QJsonDocument::fromJson(network.toUtf8(),&pe).object();QString e;if(pe.error!=QJsonParseError::NoError||n.isEmpty()){setError("Invalid network JSON");return false;}call({{"op","network"},{"network",n}},e);if(!e.isEmpty()){setError(e);return false;}
 origin_=u;network_=n;token_=token.toLatin1();busy_=true;message_="Identity network request in progress";emit changed();return true;
}
void IdentityEngine::request(const QString &path,const QJsonObject &body,int expected,Done done){
 if(!busy_||public_.value("mode").toString()!="standard"){setError("Network policy denied");return;}
 QUrl u=origin_;u.setPath(path);QNetworkRequest req(u);req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);req.setAttribute(QNetworkRequest::CacheLoadControlAttribute,QNetworkRequest::AlwaysNetwork);req.setAttribute(QNetworkRequest::CacheSaveControlAttribute,false);req.setAttribute(QNetworkRequest::CookieLoadControlAttribute,QNetworkRequest::Manual);req.setAttribute(QNetworkRequest::CookieSaveControlAttribute,QNetworkRequest::Manual);if(!token_.isEmpty())req.setRawHeader("Authorization","Bearer "+token_);req.setTransferTimeout(10000);
 QNetworkReply *r=nullptr;if(body.isEmpty())r=net_.get(req);else{req.setHeader(QNetworkRequest::ContentTypeHeader,QStringLiteral("application/json"));r=net_.post(req,QJsonDocument(body).toJson(QJsonDocument::Compact));}reply_=r;const auto ep=epoch_;
 connect(r,&QNetworkReply::downloadProgress,this,[r](qint64 got,qint64 total){if(got>24000000||total>24000000)r->abort();});
 connect(r,&QNetworkReply::finished,this,[this,r,ep,expected,done=std::move(done)](){
   if(ep!=epoch_){r->deleteLater();return;}reply_.clear();const int code=r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();auto data=r->readAll();auto err=r->error();r->deleteLater();
   if(err!=QNetworkReply::NoError||code!=expected||data.size()>24000000){setError(QStringLiteral("Gateway request unresolved (HTTP %1). Check certified state before retrying.").arg(code));return;}
   QJsonParseError p;auto j=QJsonDocument::fromJson(data,&p).object();if(p.error!=QJsonParseError::NoError||j.isEmpty()){setError("Invalid gateway response");return;}done(j);
 });
}
void IdentityEngine::syncIdentity(const QString &o,const QString &n,const QString &t){
 if(!begin(o,n,t))return;
 request("/v1/identity/snapshot",{},200,[this](QJsonObject s){const auto h=s.value("height").toInteger(-1);const auto previous=public_.value("chain_checkpoint").toObject().value("height").toInteger(0);if(h<1||h<previous||h>9007199254740991LL){setError("Invalid or regressive certified height");return;}evidenceStart_=previous+1;evidenceEnd_=qMin(h,previous+128);snapshot_=s;evidence_=QJsonArray();evidenceBytes_=QJsonDocument(s).toJson(QJsonDocument::Compact).size();nextEvidence();});
}
void IdentityEngine::nextEvidence(){
 if(!busy_)return;
 const auto target=evidenceEnd_;
 if(evidenceStart_+evidence_.size()<=target){const auto h=evidenceStart_+evidence_.size();message_=QStringLiteral("Checking certificate %1 / %2").arg(h).arg(target);emit changed();request("/v1/identity/evidence/"+QString::number(h),{},200,[this](QJsonObject e){evidenceBytes_+=QJsonDocument(e).toJson(QJsonDocument::Compact).size();if(evidenceBytes_>24000000){setError("Evidence replay exceeds lab memory budget");return;}evidence_.append(e);const auto ep=epoch_;QTimer::singleShot(70,this,[this,ep]{if(ep==epoch_)nextEvidence();});});return;}
 QJsonObject r;if(!load(r)||!busy_)return;QString error;auto checked=call({{"op","verify"},{"record",r},{"network",network_},{"snapshot",snapshot_},{"evidence",evidence_}},error);if(!error.isEmpty()){setError(error);return;}if(!save(checked,false)||!showProfile(checked))return;const auto complete=checked.value("checkpoint").toObject().value("height").toInteger(-1)==snapshot_.value("height").toInteger(-2);stopNetwork();message_=complete?"Certified historical state verified against pinned validator keys. Live freshness is not guaranteed.":"Certificate checkpoint saved. Sync again to reach a verified registry snapshot.";emit changed();
}
void IdentityEngine::submitIdentity(const QString &o,const QString &n,const QString &t,const QString &phrase,bool recover){
 if(!begin(o,n,t))return;QJsonObject r;if(!load(r)||!busy_)return;QString error;auto prepared=call({{"op","prepare"},{"record",r},{"network",network_},{"phrase",phrase},{"recover",recover}},error);if(!error.isEmpty()){setError(error);return;}
 postPrepared(prepared);
}
QString IdentityEngine::pairingTemplate(const QString &device,const QString &role){if(state_!="ready"||busy_||!hex64(device))return {};QJsonObject r;if(!load(r))return {};QString e;auto p=call({{"op","pairing_template"},{"record",r},{"device",device},{"role",role}},e);if(!e.isEmpty()){setError(e);return {};}return QString::fromUtf8(QJsonDocument(p).toJson(QJsonDocument::Compact));}
void IdentityEngine::approvePairing(const QString &o,const QString &n,const QString &t,const QString &raw,const QString &confirmedDevice){
 if(!begin(o,n,t))return;QJsonParseError pe;auto req=QJsonDocument::fromJson(raw.toUtf8(),&pe).object();auto device=req.value("payload").toObject().value("operation").toObject().value("device_key").toString();if(raw.size()>4096||pe.error!=QJsonParseError::NoError||!hex64(device)||device!=confirmedDevice){setError("Compare the full device key on both devices before approving");return;}QJsonObject r;if(!load(r)||!busy_)return;QString error;auto prepared=call({{"op","approve_pairing"},{"record",r},{"network",network_},{"request",req}},error);if(!error.isEmpty()){setError(error);return;}postPrepared(prepared);
}
void IdentityEngine::revokeDevice(const QString &o,const QString &n,const QString &t,const QString &device){if(!hex64(device)||!begin(o,n,t))return;QJsonObject r;if(!load(r)||!busy_)return;QString error;auto prepared=call({{"op","revoke"},{"record",r},{"network",network_},{"device",device}},error);if(!error.isEmpty()){setError(error);return;}postPrepared(prepared);}
void IdentityEngine::postPrepared(const QJsonObject &prepared){QString error;
 auto info=call({{"op","pending_id"},{"record",prepared}},error);if(!error.isEmpty()||!hex64(info.value("id").toString())){setError("Invalid pending identity operation");return;}
 if(!save(prepared,false)||!showProfile(prepared)||!busy_)return;
 const auto id=info.value("id").toString();request("/v1/identity/operations",prepared.value("pending").toObject(),202,[this,id](QJsonObject a){if(a.value("operation_id").toString()!=id||a.value("status").toString()!="queued_locally_not_finalized"||!a.value("fee_spd").isDouble()||a.value("fee_spd").toDouble()!=0){setError("Unexpected queue receipt. Sync certified state before retrying.");return;}stopNetwork();message_="Queued free Identity Operation. NOT finalized. Sync to verify registration or device enrollment.";emit changed();});
}
