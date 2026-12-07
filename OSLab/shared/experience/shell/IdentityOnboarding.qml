import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
Item {
    id: root
    required property QtObject tokens
    signal closeRequested()
    property int stage: 0
    property bool restoring: false
    property string chosenMode: "standard"
    property bool recoveryConsent: false
    readonly property bool ready: identityLab.state === "ready"
    function clearInputs() { words.text=""; bearer.text=""; actionWords.text=""; recoveryConsent=false; stage=0; restoring=false; pairTemplate.text="";pairResponse.text="";deviceKey.text="";compareDevice.checked=false;revokeKey.text="";revokeConsent.checked=false; Qt.inputMethod.hide() }
    Connections { target: identityLab; function onChanged() { if(identityLab.state!=="ready" && identityLab.state!=="new") root.clearInputs() } }
    onVisibleChanged: if(!visible) { clearInputs(); identityLab.cancelPhrase() }
    Rectangle { anchors.fill:parent; color:root.tokens.background }
    ScrollView {
        id: scroll
        anchors.fill: parent; anchors.margins: root.tokens.pageMargin; clip:true; contentWidth:availableWidth
        ColumnLayout {
            width:scroll.availableWidth; spacing:16
            RowLayout {
                Layout.fillWidth:true
                Text { Layout.fillWidth:true; text:"SPYDER  /  ID"; color:root.tokens.muted; font.pixelSize:13; font.weight:Font.DemiBold }
                UI.ActionPill { tokens:root.tokens; text:"Done"; visible:root.ready; onClicked:root.closeRequested() }
            }
            Text { Layout.fillWidth:true; text:root.ready?"Your identity.":identityLab.state==="locked"?"Unlock Spyder ID":identityLab.state==="unavailable"?"Protected storage unavailable":root.stage===0?"Welcome to Spyder":root.stage===1?"Your 24 words":root.stage===2?"Confirm your recovery": "Choose your security"; color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
            Text { Layout.fillWidth:true; text:"EXPERIMENTAL DEVNET · TEST PHRASES ONLY"; color:root.tokens.accent; font.pixelSize:12; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
            Text { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===0; text:"One identity. No email, SMS or cloud password. Your recovery phrase is your responsibility. This iOS Lab cannot attest Linux secure boot or provide hardware isolation."; color:root.tokens.muted; wrapMode:Text.WordWrap; font.pixelSize:16 }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===0; tokens:root.tokens; text:"Create test Spyder ID"; onClicked:{root.restoring=false;identityLab.generate();if(identityLab.phrase.length>0)root.stage=1} }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===0; tokens:root.tokens; text:"Restore test Spyder ID"; onClicked:{root.restoring=true;root.stage=2} }
            Text { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===1; text:"Write the words in order on paper. Never use the screenshot, clipboard or a real funded wallet seed in this Lab."; color:root.tokens.muted; wrapMode:Text.WordWrap }
            GridLayout {
                Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===1; columns:2; columnSpacing:8; rowSpacing:6
                Repeater { model:root.stage===1&&identityLab.phrase.length>0?identityLab.phrase.split(" "):[]
                    delegate:Rectangle { required property string modelData; required property int index; Layout.fillWidth:true; implicitHeight:36; radius:12; color:root.tokens.surface
                        Text { anchors.centerIn:parent; text:(index+1)+".  "+modelData; color:root.tokens.ink; font.pixelSize:14 }
                    }
                }
            }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===1; tokens:root.tokens; text:"I wrote all 24 words"; onClicked:root.stage=2 }
            Text { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===2; text:root.restoring?"Enter a valid 24-word English test recovery phrase. Existing local identities cannot be overwritten.":"Re-enter all 24 words to confirm the backup. Losing every device and the recovery phrase means permanent loss of identity."; color:root.tokens.muted; wrapMode:Text.WordWrap }
            TextField { id:words; Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===2; placeholderText:"24 recovery words"; echoMode:TextInput.Password; inputMethodHints:Qt.ImhHiddenText|Qt.ImhSensitiveData|Qt.ImhNoPredictiveText|Qt.ImhNoAutoUppercase; maximumLength:512; selectByMouse:false }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===2; tokens:root.tokens; text:"Continue"; enabled:words.text.trim().split(/\s+/).length===24; onClicked:{words.focus=false;Qt.inputMethod.hide();root.stage=3} }
            Text { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===3; text:"Your test device credential will be stored in the iOS Keychain, requiring a device passcode or biometrics. The recovery phrase and root private key are not persisted."; wrapMode:Text.WordWrap; color:root.tokens.muted }
            Repeater { model:["standard","sovereign"]
                delegate:UI.ActionPill { required property string modelData; Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===3; tokens:root.tokens; text:(root.chosenMode===modelData?"✓  ":"")+ (modelData==="standard"?"Standard · explicit network access":"Sovereign · Lab network denied"); onClicked:root.chosenMode=modelData }
            }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage===3; tokens:root.tokens; text:"Create protected identity"; onClicked:{identityLab.enroll(words.text,root.chosenMode,root.restoring);words.text="";if(!root.ready)root.stage=2;else root.stage=0} }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="new"&&root.stage>0; tokens:root.tokens; text:"Cancel setup"; onClicked:{identityLab.cancelPhrase();root.clearInputs()} }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="locked"; tokens:root.tokens; text:"Unlock using device authentication"; onClicked:identityLab.unlock() }
            Text { Layout.fillWidth:true; visible:identityLab.state==="unavailable"; text:"An iOS passcode-protected Keychain is required. Desktop preview does not store secrets."; color:root.tokens.muted; wrapMode:Text.WordWrap }
            UI.ActionPill { Layout.fillWidth:true; visible:identityLab.state==="unavailable"&& !labEmbedded; tokens:root.tokens; text:"Return to desktop preview"; onClicked:root.closeRequested() }
            ColumnLayout {
                Layout.fillWidth:true; visible:root.ready; spacing:12
                Text { Layout.fillWidth:true; text:"Spyder ID · Wallet-compatible public identity"; color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; text:identityLab.profile.id||""; color:root.tokens.ink; font.pixelSize:14; wrapMode:Text.WrapAnywhere }
                Text { Layout.fillWidth:true; text:"Security mode: "+(identityLab.profile.mode==="sovereign"?"Sovereign":"Standard"); color:root.tokens.ink; font.pixelSize:20 }
                UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:identityLab.profile.mode==="sovereign"?"Switch to Standard":"Switch to Sovereign"; enabled:!identityLab.profile.legacy&&(!identityLab.busy||identityLab.profile.mode==="standard"); onClicked:{bearer.text="";root.recoveryConsent=false;identityLab.setSecurityMode(identityLab.profile.mode==="standard"?"sovereign":"standard")} }
                Text { Layout.fillWidth:true; text:"Sovereign disables real Lab network requests. It does not control iOS networking, sensors, kernel, or Kelvin."; color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; text:"Identity Protocol · 0 SPD"; color:root.tokens.ink; font.pixelSize:23; font.weight:Font.DemiBold }
                Text { Layout.fillWidth:true; text:"No transfer, balance or fee. Import network.json from your own trusted validator setup, never from the gateway itself. Test identities only."; color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; text:identityLab.profile.legacy?"Legacy record — migration required":identityLab.profile.checkpoint?"Verified historical state: "+identityLab.profile.checkpoint.state+" · block "+identityLab.profile.checkpoint.height:"Local only · not registered"; color:root.tokens.ink; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; visible:!!identityLab.profile.chain_checkpoint; text:"Verified certificate height: "+(identityLab.profile.chain_checkpoint?identityLab.profile.chain_checkpoint.height:0); color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; text:"Controller: "+(identityLab.profile.controller_public||""); color:root.tokens.muted; wrapMode:Text.WrapAnywhere }
                TextField { id:actionWords; Layout.fillWidth:true; placeholderText:"24 test words (register / recover / migrate)"; echoMode:TextInput.Password; inputMethodHints:Qt.ImhSensitiveData|Qt.ImhNoPredictiveText|Qt.ImhNoAutoUppercase; maximumLength:512; selectByMouse:false; enabled:!identityLab.busy }
                UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; visible:!!identityLab.profile.legacy; text:"Migrate legacy local identity"; enabled:!identityLab.busy; onClicked:{identityLab.migrate(actionWords.text);actionWords.text=""} }
                ColumnLayout { Layout.fillWidth:true; visible:!identityLab.profile.legacy; enabled:identityLab.profile.mode==="standard"&&!identityLab.busy; spacing:8
                    TextField { id:gateway; Layout.fillWidth:true; placeholderText:"https://identity-lab-gateway"; inputMethodHints:Qt.ImhUrlCharactersOnly|Qt.ImhNoPredictiveText; maximumLength:300 }
                    TextArea { id:networkConfig; Layout.fillWidth:true; Layout.preferredHeight:100; placeholderText:"Trusted network.json (validator pins)"; wrapMode:TextEdit.WrapAnywhere; onTextChanged:if(length>16384)text=text.substring(0,16384) }
                    TextField { id:bearer; Layout.fillWidth:true; placeholderText:"Gateway token (64 hex)"; echoMode:TextInput.Password; inputMethodHints:Qt.ImhSensitiveData|Qt.ImhNoPredictiveText|Qt.ImhNoAutoUppercase; maximumLength:64; selectByMouse:false }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Sync and verify certified state"; onClicked:{identityLab.syncIdentity(gateway.text,networkConfig.text,bearer.text);bearer.text=""} }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:identityLab.profile.pending?"Retry saved operation":"Register / enroll this device"; enabled:!!identityLab.profile.checkpoint; onClicked:{identityLab.submitIdentity(gateway.text,networkConfig.text,bearer.text,actionWords.text,false);actionWords.text="";bearer.text=""} }
                    CheckBox { Layout.fillWidth:true; text:"Recovery revokes every old device"; checked:root.recoveryConsent; onToggled:root.recoveryConsent=checked }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Recover identity and revoke old devices"; enabled:root.recoveryConsent&&!!identityLab.profile.checkpoint&&!identityLab.profile.pending; onClicked:{identityLab.submitIdentity(gateway.text,networkConfig.text,bearer.text,actionWords.text,true);actionWords.text="";bearer.text="";root.recoveryConsent=false} }
                }
                ColumnLayout { Layout.fillWidth:true; visible:!identityLab.profile.legacy; enabled:identityLab.profile.mode==="standard"&&!identityLab.busy&&!!identityLab.profile.checkpoint&&!identityLab.profile.pending
                    Text { Layout.fillWidth:true; text:"Connect another device · signed pairing"; color:root.tokens.ink; font.pixelSize:20; wrapMode:Text.WordWrap }
                    TextField { id:deviceKey; Layout.fillWidth:true; placeholderText:"Full public device key (64 hex)"; maximumLength:64 }
                    ComboBox { id:deviceRole; Layout.fillWidth:true; model:["wallet","kelvin","os"] }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Create pairing template"; enabled:deviceKey.text.length===64; onClicked:pairTemplate.text=identityLab.pairingTemplate(deviceKey.text,deviceRole.currentText) }
                    TextArea { id:pairTemplate; Layout.fillWidth:true; Layout.preferredHeight:90; readOnly:true; selectByMouse:true; wrapMode:TextEdit.WrapAnywhere; placeholderText:"Copy template to target device" }
                    TextArea { id:pairResponse; Layout.fillWidth:true; Layout.preferredHeight:90; wrapMode:TextEdit.WrapAnywhere; placeholderText:"Paste signed pairing request"; onTextChanged:if(length>4096)text=text.substring(0,4096) }
                    CheckBox { id:compareDevice; Layout.fillWidth:true; text:"I compared the full device key in person" }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Approve and submit device"; enabled:compareDevice.checked&&pairResponse.length>0; onClicked:{identityLab.approvePairing(gateway.text,networkConfig.text,bearer.text,pairResponse.text,deviceKey.text);bearer.text="";compareDevice.checked=false;pairResponse.text=""} }
                }
                ColumnLayout { Layout.fillWidth:true; visible:!identityLab.profile.legacy; enabled:identityLab.profile.mode==="standard"&&!identityLab.busy&&!!identityLab.profile.checkpoint&&!identityLab.profile.pending
                    Text { Layout.fillWidth:true; text:"Trusted devices · certified historical record"; color:root.tokens.ink; font.pixelSize:20; wrapMode:Text.WordWrap }
                    TextArea { Layout.fillWidth:true; Layout.preferredHeight:100; readOnly:true; selectByMouse:true; wrapMode:TextEdit.WrapAnywhere; text:identityLab.profile.checkpoint&&identityLab.profile.checkpoint.record?JSON.stringify(identityLab.profile.checkpoint.record.devices,null,2):"No certified devices" }
                    TextField { id:revokeKey; Layout.fillWidth:true; placeholderText:"Full public key to revoke"; maximumLength:64 }
                    CheckBox { id:revokeConsent; Layout.fillWidth:true; text:"I understand this revokes this device's network access" }
                    UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Revoke device · free"; enabled:revokeConsent.checked&&revokeKey.text.length===64; onClicked:{identityLab.revokeDevice(gateway.text,networkConfig.text,bearer.text,revokeKey.text);bearer.text="";revokeConsent.checked=false;revokeKey.text=""} }
                }
                Text { Layout.fillWidth:true; visible:!!identityLab.profile.pending; text:"Saved signed operation. Queue acceptance is not finality. Sync before retrying."; color:root.tokens.muted; wrapMode:Text.WordWrap }
                BusyIndicator { Layout.alignment:Qt.AlignHCenter; running:identityLab.busy; visible:running }
                UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Lock identity"; onClicked:identityLab.lock() }
            }
            Text { Layout.fillWidth:true; visible:identityLab.message.length>0; text:identityLab.message; color:root.tokens.accent; wrapMode:Text.WordWrap; font.pixelSize:15 }
            Item { implicitHeight:24 }
        }
    }
}
