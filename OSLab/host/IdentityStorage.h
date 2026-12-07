#pragma once
#include <QByteArray>
#include <QString>
// Lab-specific namespace, never reads Root/Wallet credentials. On desktop no persisted secrets.
namespace IdentityStorage {
 enum class State { Missing, Present, Unavailable };
 State state();
 bool read(QByteArray &out, QString &error);
 bool insert(const QByteArray &data, QString &error);
 bool update(const QByteArray &data, QString &error);
}
