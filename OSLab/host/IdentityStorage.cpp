#include "IdentityStorage.h"
// Never write a seed or secret to QSettings/files on an untrusted desktop preview.
namespace IdentityStorage {
State state(){return State::Unavailable;}
static bool unavailable(QString &e){e=QStringLiteral("Desktop preview: protected iOS storage is unavailable");return false;}
bool read(QByteArray &,QString &e){return unavailable(e);}
bool insert(const QByteArray &,QString &e){return unavailable(e);}
bool update(const QByteArray &,QString &e){return unavailable(e);}
}
