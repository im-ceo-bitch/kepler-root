#if !__has_feature(objc_arc)
#error Spyder Lab Objective-C++ bridge requires ARC.
#endif
#import <Security/Security.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Foundation/Foundation.h>
#include "IdentityStorage.h"
namespace IdentityStorage {
static NSMutableDictionary *query(){return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrService:@"com.spyder.root.oslab.identity.v1",(__bridge id)kSecAttrAccount:@"credential"} mutableCopy];}
static QString fail(OSStatus s){return QStringLiteral("Protected storage unavailable or authentication cancelled (%1)").arg(s);}
State state(){@autoreleasepool{
 NSMutableDictionary *q=query();q[(__bridge id)kSecReturnAttributes]=@YES;q[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
 q[(__bridge id)kSecUseAuthenticationUI]=(__bridge id)kSecUseAuthenticationUIFail;
 CFTypeRef obj=nullptr;OSStatus s=SecItemCopyMatching((__bridge CFDictionaryRef)q,&obj);if(obj)CFRelease(obj);
 if(s==errSecItemNotFound)return State::Missing;if(s==errSecSuccess||s==errSecInteractionNotAllowed||s==errSecAuthFailed)return State::Present;return State::Unavailable;
}}
bool read(QByteArray &out,QString &error){@autoreleasepool{
 NSMutableDictionary *q=query();q[(__bridge id)kSecReturnData]=@YES;q[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
 q[(__bridge id)kSecUseOperationPrompt]=@"Unlock your experimental Spyder ID";
 CFTypeRef obj=nullptr;OSStatus s=SecItemCopyMatching((__bridge CFDictionaryRef)q,&obj);
 if(s!=errSecSuccess||!obj){if(obj)CFRelease(obj);error=fail(s);return false;}
 NSData *d=CFBridgingRelease(obj);if(d.length==0||d.length>65536){error=QStringLiteral("Invalid protected record");return false;}
 out=QByteArray((const char*)d.bytes,qsizetype(d.length));return true;
}}
bool insert(const QByteArray &data,QString &error){@autoreleasepool{
 LAContext *context=[LAContext new];NSError *authError=nil;if(![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&authError]){error=QStringLiteral("Set an iPhone device passcode first");return false;}
 CFErrorRef e=nullptr;SecAccessControlRef acl=SecAccessControlCreateWithFlags(kCFAllocatorDefault,kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,kSecAccessControlUserPresence,&e);
 if(!acl){if(e)CFRelease(e);error=QStringLiteral("Cannot create passcode-protected Keychain item");return false;}if(e)CFRelease(e);
 NSMutableDictionary *q=query();q[(__bridge id)kSecAttrAccessControl]=CFBridgingRelease(acl);q[(__bridge id)kSecAttrSynchronizable]=@NO;
 q[(__bridge id)kSecValueData]=[NSData dataWithBytes:data.constData() length:data.size()];
 OSStatus s=SecItemAdd((__bridge CFDictionaryRef)q,nullptr);if(s!=errSecSuccess){error=fail(s);return false;}return true;
}}
bool update(const QByteArray &data,QString &error){@autoreleasepool{
 NSMutableDictionary *q=query();q[(__bridge id)kSecUseOperationPrompt]=@"Authorize Spyder ID change";
 NSDictionary *v=@{(__bridge id)kSecValueData:[NSData dataWithBytes:data.constData() length:data.size()]};
 OSStatus s=SecItemUpdate((__bridge CFDictionaryRef)q,(__bridge CFDictionaryRef)v);if(s!=errSecSuccess){error=fail(s);return false;}return true;
}}
}
