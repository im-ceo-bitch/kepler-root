#pragma once
#include <QObject>
#include <QVariantMap>
#include <QTimer>
#include <QSettings>
#include <QtGlobal>
class Simulation final : public QObject {
 Q_OBJECT
 Q_PROPERTY(QVariantMap snapshot READ snapshot NOTIFY changed)
 Q_PROPERTY(QVariantMap data READ data NOTIFY changed)
 Q_PROPERTY(QVariantMap preferences READ preferences NOTIFY preferencesChanged)
 Q_PROPERTY(QString status READ status NOTIFY changed)
 Q_PROPERTY(QString language READ language NOTIFY languageChanged)
 Q_PROPERTY(QString message READ status NOTIFY changed)
 Q_PROPERTY(bool busy READ busy NOTIFY changed)
 int tick=0, brightnessValue=60, volumeValue=45; bool wifi=true, bluetooth=false, sovereign=false;
 QVariantMap prefs{{"dark",true},{"reduceMotion",false},{"reducedTransparency",false}};
 QTimer timer;
 QString languageValue=QStringLiteral("ru");
public:
 explicit Simulation(QObject *parent=nullptr):QObject(parent){QSettings settings(QStringLiteral("Spyder"),QStringLiteral("OSLab")); languageValue=settings.value(QStringLiteral("language"),QStringLiteral("ru")).toString()==QStringLiteral("en")?QStringLiteral("en"):QStringLiteral("ru");timer.setInterval(1800);connect(&timer,&QTimer::timeout,this,&Simulation::refresh);timer.start();}
 QVariantMap snapshot() const {return {{"battery_percent",84},{"memory_used_kib",780*1024},{"max_thermal_c",31+(tick%5)}};}
 QVariantMap data() const {return {{"model","Spyder Lab (simulation)"},{"kernel","Simulated Foundation 029"},{"cpu_load",QVariantMap{{"cpu",12+(tick*7)%31}}},{"memory",QVariantMap{{"used_kib",780*1024}}},{"brightness",QVariantMap{{"available",true},{"writable_mount",true},{"percent",brightnessValue}}},{"battery",QVariantList{QVariantMap{{"percent",84},{"status","Discharging"},{"temp_tenths_c",310}}}},{"lab_wifi",wifi},{"lab_bluetooth",bluetooth},{"lab_volume",volumeValue}};}
 QString language()const{return languageValue;}
 Q_INVOKABLE void setLanguage(const QString& value){if((value!="ru"&&value!="en")||value==languageValue)return;languageValue=value;QSettings settings(QStringLiteral("Spyder"),QStringLiteral("OSLab"));settings.setValue(QStringLiteral("language"),value);emit languageChanged();}
 QVariantMap preferences()const{return prefs;}
 QString status()const{return QStringLiteral("SIMULATION · no device controls");}
 bool busy()const{return false;}
 Q_INVOKABLE void setMode(int mode){if(mode==3){timer.stop();return;}timer.setInterval(mode==1?10000:mode==2?1000:1800);if(!timer.isActive())timer.start();}
 Q_INVOKABLE void refresh(){tick=(tick+1)%100;emit changed();}
 Q_INVOKABLE void refreshProcesses(){refresh();}
 Q_INVOKABLE void refreshNow(bool){refresh();}
 Q_INVOKABLE void savePreference(const QString&key,bool value){if(!prefs.contains(key))return;prefs[key]=value;emit preferencesChanged();}
 Q_INVOKABLE void brightness(int value){brightnessValue=qBound(5,value,100);emit changed();}
 Q_INVOKABLE void volume(int value){volumeValue=qBound(0,value,100);emit changed();}
 void setSovereign(bool v){if(sovereign==v)return;sovereign=v;if(v){wifi=false;bluetooth=false;}emit changed();}
 Q_INVOKABLE void toggleControl(const QString& key){if(sovereign&&(key=="Wi-Fi"||key=="Bluetooth"))return;if(key=="Wi-Fi")wifi=!wifi;else if(key=="Bluetooth")bluetooth=!bluetooth;else if(key=="Sound")volumeValue=volumeValue?0:45;else return;emit changed();}
 Q_INVOKABLE bool request(const QString&,const QVariantMap&){return false;}
 Q_PROPERTY(QVariantMap response READ response NOTIFY changed)
 QVariantMap response()const{return {{"ok",false},{"message","Simulation: no privileged service"}};}
signals: void languageChanged(); void changed(); void preferencesChanged();
};
