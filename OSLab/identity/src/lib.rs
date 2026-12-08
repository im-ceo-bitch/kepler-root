use bip39::{Language, Mnemonic};
use ed25519_dalek::SigningKey;
use hkdf::Hkdf;
use rand::{rngs::OsRng, RngCore};
use serde_json::{json, Value};
use sha2::Sha256;
use spider_chain::{crypto, consensus::ValidatorSet, identity::{self, commitment::IDENTITY_CHAIN_ID, light::LightClient, device::public_key, Operation, Payload, SignedOperation, DeviceRole}};
use std::{ffi::{c_char, CString}, panic::{catch_unwind, AssertUnwindSafe}};
use zeroize::{Zeroize, Zeroizing};
type Result<T> = std::result::Result<T, &'static str>;
const SALT: &[u8] = b"com.spyder.wallet.root.v1";
const CONTROLLER: &[u8] = b"spyder.os.controller.v2\0";
const DEVICE: &[u8] = b"spyder.os.device.v1\0";
fn text<'a>(v: &'a Value, k: &str) -> Result<&'a str> { v.get(k).and_then(Value::as_str).ok_or("invalid_text_field") }
fn num(v: &Value,k: &str) -> Result<u64> { v.get(k).and_then(Value::as_u64).ok_or("invalid_integer_field") }
fn bytes<const N:usize>(s:&str)->Result<[u8;N]> {
    if s.len()!=N*2 || !s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)) {return Err("invalid_hex");}
    let mut b=[0;N]; hex::decode_to_slice(s,&mut b).map_err(|_|"invalid_hex")?; Ok(b)
}
fn random32()->Result<Zeroizing<[u8;32]>> {let mut b=Zeroizing::new([0;32]);OsRng.try_fill_bytes(&mut *b).map_err(|_|"random_unavailable")?;Ok(b)}
fn phrase(s:&str)->Result<Zeroizing<String>> {
    if s.len()>512 || !s.is_ascii(){return Err("expected_24_english_words");}
    let p=Zeroizing::new(s.to_ascii_lowercase().split_whitespace().collect::<Vec<_>>().join(" "));
    let m=Mnemonic::parse_in_normalized(Language::English,&p).map_err(|_|"invalid_bip39_checksum_or_words")?;
    if m.word_count()!=24{return Err("expected_24_english_words");} Ok(p)
}
fn derive(p:&str,domain:&[u8])->Result<SigningKey> {
    let mut k=Zeroizing::new([0;32]);Hkdf::<Sha256>::new(Some(SALT),p.as_bytes()).expand(domain,&mut *k).map_err(|_|"derivation_failed")?;
    Ok(SigningKey::from_bytes(&k))
}
fn pubkey(k:&SigningKey)->[u8;32]{k.verifying_key().to_bytes()}
fn message(domain:&[u8],id:&[u8;32],key:&[u8;32])->Vec<u8>{[domain,&id[..],&key[..]].concat()}
fn mode(s:&str)->Result<&str>{if matches!(s,"standard"|"sovereign"){Ok(s)}else{Err("invalid_mode")}}
fn enroll(p:&str,m:&str)->Result<Value>{
 let p=phrase(p)?; let root=derive(&p,b"identity-signing.v1")?; let c=SigningKey::from_bytes(&*random32()?); let d=SigningKey::from_bytes(&*random32()?); let id=pubkey(&root);
 Ok(json!({"version":2,"id":hex::encode(id),"mode":mode(m)?,"controller_private":hex::encode(c.to_bytes()),"controller_public":public_key(&c),"controller_proof":hex::encode(crypto::sign(&root,&message(CONTROLLER,&id,&pubkey(&c)))),"device_private":hex::encode(d.to_bytes()),"device_public":public_key(&d),"device_signature":hex::encode(crypto::sign(&root,&message(DEVICE,&id,&pubkey(&d)))),"checkpoint":null,"chain_checkpoint":null,"pending":null}))
}
fn key(r:&Value,f:&str)->Result<SigningKey>{let b=Zeroizing::new(bytes::<32>(text(r,f)?)?);Ok(SigningKey::from_bytes(&b))}
fn validate(r:&Value)->Result<()> {
 if num(r,"version")?!=2{return Err("legacy_record_requires_migration");}mode(text(r,"mode")?)?;
 let id=bytes::<32>(text(r,"id")?)?; let c=pubkey(&key(r,"controller_private")?);let d=pubkey(&key(r,"device_private")?);
 if c==id||d==id||c==d||hex::encode(c)!=text(r,"controller_public")?||hex::encode(d)!=text(r,"device_public")?||!crypto::verify(&id,&message(CONTROLLER,&id,&c),&bytes::<64>(text(r,"controller_proof")?)?)||!crypto::verify(&id,&message(DEVICE,&id,&d),&bytes::<64>(text(r,"device_signature")?)?){return Err("credential_signature_invalid");}Ok(())
}
fn root_for(r:&Value,p:&str)->Result<SigningKey>{let p=phrase(p)?;let k=derive(&p,b"identity-signing.v1")?;if public_key(&k)!=text(r,"id")?{return Err("wrong_recovery_phrase");}Ok(k)}
fn public(r:&Value)->Result<Value>{if num(r,"version")?==1{return Ok(json!({"id":text(r,"id")?,"mode":mode(text(r,"mode")?)?,"legacy":true}));}validate(r)?;Ok(json!({"id":r["id"],"mode":r["mode"],"controller_public":r["controller_public"],"device_public":r["device_public"],"checkpoint":r["checkpoint"],"chain_checkpoint":r["chain_checkpoint"],"pending":r["pending"],"legacy":false}))}
fn allowed(r:&Value)->Result<()> {validate(r)?;if text(r,"mode")?!="standard"{return Err("sovereign_network_denied");}Ok(())}
fn network(v:&Value)->Result<(ValidatorSet,String,String)> {
 let g=text(v,"genesis_hash")?.to_owned();let h=text(v,"validator_set_hash")?.to_owned();bytes::<32>(&g)?;bytes::<32>(&h)?;
 let set:ValidatorSet=serde_json::from_value(v["validators"].clone()).map_err(|_|"invalid_membership")?;
 if text(v,"chain_id")?!=IDENTITY_CHAIN_ID||set.members.len()!=4{return Err("wrong_lab_network");}
 LightClient::new(set.clone(),&g,&h).map_err(|_|"untrusted_membership")?;Ok((set,g,h))
}
fn verify(mut r:Value,n:&Value,s:&Value,e:&Value)->Result<Value>{
 allowed(&r)?;let (set,g,h)=network(n)?;
 let old=&r["chain_checkpoint"];let previous=if old.is_null(){0}else{if text(old,"genesis")?!=g||text(old,"membership")?!=h{return Err("pinned_network_changed");}num(old,"height")?};
 let mut client=if previous==0{LightClient::new(set,&g,&h)}else{LightClient::resume_trusted(set,&g,&h,previous,text(old,"hash")?,num(old,"timestamp_ms")?,text(old,"root")?)}.map_err(|_|"invalid_local_checkpoint")?;
 let target=num(s,"height")?;let list=e.as_array().ok_or("invalid_evidence")?;if target==0||target<previous||list.len() as u64!=(target-previous).min(128){return Err("invalid_or_rollback_height");}
 for item in list{let raw=serde_json::to_vec(item).map_err(|_|"bad_evidence")?;client.follow_wire(&raw).map_err(|_|"invalid_finality_evidence")?;}
 r["chain_checkpoint"]=json!({"genesis":g,"membership":h,"height":client.height(),"hash":client.block_hash(),"timestamp_ms":client.timestamp_ms(),"root":client.identity_root().ok_or("missing_root")?});
 if client.height()<target{return Ok(r);} // No registry claim or signing until the snapshot is verified.
 if client.height()!=target||client.identity_root()!=Some(text(s,"state_root")?){return Err("snapshot_commitment_mismatch");}
 let reg=client.verify_snapshot(text(s,"snapshot")?.as_bytes()).map_err(|_|"invalid_registry_snapshot")?;
 let id=text(&r,"id")?;let found=reg.identity(id);let active=reg.active_device(id,text(&r,"device_public")?).map(|x|x.role==DeviceRole::Os).unwrap_or(false);
 let state=match found{None=>"unregistered",Some(x) if active&&x.controller_key==r["controller_public"].as_str().unwrap_or("")=>"active",Some(_) if active=>"active_external_controller",Some(x) if x.controller_key==r["controller_public"].as_str().unwrap_or("")&&x.devices.contains_key(text(&r,"device_public")?)=>"device_revoked_recovery_required",Some(x) if x.controller_key==r["controller_public"].as_str().unwrap_or("")=>"enroll_required",Some(_)=>"recovery_or_pairing_required"};
 let cp=json!({"genesis":g,"membership":h,"height":target,"hash":client.block_hash(),"state":state,"record":found});
 if !r["pending"].is_null(){let op:SignedOperation=serde_json::from_value(r["pending"].clone()).map_err(|_|"bad_saved_operation")?;if op.payload.genesis_hash!=g{return Err("pending_network_mismatch");}let consumed=found.map(|x|x.next_sequence>op.payload.sequence).unwrap_or(false);if consumed||target>=op.payload.valid_until{r["pending"]=Value::Null;}}
 r["checkpoint"]=cp;Ok(r)
}
fn prepare(mut r:Value,n:&Value,p:&str,recover:bool)->Result<Value>{
 allowed(&r)?;let (_,g,h)=network(n)?;let cp=&r["checkpoint"];if num(cp,"height")?!=num(&r["chain_checkpoint"],"height")?||text(cp,"genesis")?!=g||text(cp,"membership")?!=h{return Err("sync_verified_network_first");}
 if !r["pending"].is_null(){if recover{return Err("resolve_pending_first");}return Ok(r);}
 let first=num(cp,"height")?.checked_add(1).ok_or("height_overflow")?;let state=text(cp,"state")?;
 let controller=key(&r,"controller_private")?;let device=key(&r,"device_private")?;let id=text(&r,"id")?.to_owned();
 let (seq,op,author,proof)=if recover{
  if state=="unregistered"{return Err("cannot_recover_unregistered");}let root=root_for(&r,p)?;let replacement=SigningKey::from_bytes(&*random32()?);
  (num(&cp["record"],"next_sequence")?,Operation::RecoveryReset{new_controller_key:public_key(&replacement)},root,replacement)
 }else if state=="unregistered"{(0,Operation::IdentityRegister{controller_key:public_key(&controller)},root_for(&r,p)?,controller)}
 else if state=="enroll_required"{(num(&cp["record"],"next_sequence")?,Operation::DeviceEnroll{device_key:public_key(&device),role:DeviceRole::Os},controller,device)}else{return Err("no_registration_action_or_pairing_required");};
 let payload=Payload{version:identity::VERSION,chain_id:IDENTITY_CHAIN_ID.into(),genesis_hash:g,identity_id:id,sequence:seq,valid_from:first,valid_until:first.checked_add(128).ok_or("height_overflow")?,author_key:public_key(&author),operation:op};
 let signature=hex::encode(crypto::sign(&author,&payload.signing_bytes().map_err(|_|"bad_payload")?));let key_proof=Some(hex::encode(crypto::sign(&proof,&payload.key_proof_bytes().map_err(|_|"bad_proof")?)));
 let envelope=SignedOperation{payload,signature,key_proof};envelope.verify_crypto().map_err(|_|"bad_signature")?;
 if recover{let id=bytes::<32>(text(&r,"id")?)?;let d=SigningKey::from_bytes(&*random32()?);r["device_private"]=json!(hex::encode(d.to_bytes()));r["device_public"]=json!(public_key(&d));r["device_signature"]=json!(hex::encode(crypto::sign(&author,&message(DEVICE,&id,&pubkey(&d)))));r["controller_private"]=json!(hex::encode(proof.to_bytes()));r["controller_public"]=json!(public_key(&proof));r["controller_proof"]=json!(hex::encode(crypto::sign(&author,&message(CONTROLLER,&id,&pubkey(&proof)))));}
 r["pending"]=serde_json::to_value(envelope).map_err(|_|"serialization")?;validate(&r)?;Ok(r)
}
fn pairing_template(r:&Value,device:&str,role:&str)->Result<Value>{
 allowed(r)?;let cp=&r["checkpoint"];if num(cp,"height")?!=num(&r["chain_checkpoint"],"height")?{return Err("sync_registry_first");}let record=&cp["record"];let role=match role{"wallet"=>DeviceRole::Wallet,"kelvin"=>DeviceRole::Kelvin,"os"=>DeviceRole::Os,_=>return Err("invalid_role")};
 if !r["pending"].is_null()||text(record,"controller_key")?!=text(r,"controller_public")?{return Err("controller_or_pending_mismatch");}
 let first=num(cp,"height")?.checked_add(1).ok_or("height_overflow")?;
 let p=Payload{version:identity::VERSION,chain_id:IDENTITY_CHAIN_ID.into(),genesis_hash:text(cp,"genesis")?.into(),identity_id:text(r,"id")?.into(),sequence:num(record,"next_sequence")?,valid_from:first,valid_until:first.checked_add(128).ok_or("height_overflow")?,author_key:text(r,"controller_public")?.into(),operation:Operation::DeviceEnroll{device_key:device.into(),role}};
 p.signing_bytes().map_err(|_|"invalid_pairing_key")?;serde_json::to_value(p).map_err(|_|"serialization")
}
fn approve_pairing(mut r:Value,n:&Value,request:&Value)->Result<Value>{
 allowed(&r)?;let (_,g,h)=network(n)?;let cp=&r["checkpoint"];if num(cp,"height")?!=num(&r["chain_checkpoint"],"height")?||text(cp,"genesis")?!=g||text(cp,"membership")?!=h{return Err("sync_verified_network_first");}
 let raw=serde_json::to_vec(request).map_err(|_|"invalid_pairing")?;let req=identity::device::PairingRequest::from_wire(&raw).map_err(|_|"invalid_pairing")?;
 let (device,role)=match &req.payload.operation{Operation::DeviceEnroll{device_key,role}=>(device_key,*role),_=>return Err("invalid_pairing")};
 let role_str=match role{DeviceRole::Os=>"os",DeviceRole::Wallet=>"wallet",DeviceRole::Kelvin=>"kelvin"};
 let expected=pairing_template(&r,device,role_str)?;if expected!=serde_json::to_value(&req.payload).map_err(|_|"serialization")?{return Err("pairing_changed_resync_and_restart");}
 let k=key(&r,"controller_private")?;let signature=hex::encode(crypto::sign(&k,&req.payload.signing_bytes().map_err(|_|"invalid_pairing")?));let op=SignedOperation{payload:req.payload,signature,key_proof:Some(req.key_proof)};
 op.verify_crypto().map_err(|_|"invalid_device_proof")?;r["pending"]=serde_json::to_value(op).map_err(|_|"serialization")?;Ok(r)
}
fn revoke(mut r:Value,n:&Value,device:&str)->Result<Value>{
 allowed(&r)?;let (_,g,h)=network(n)?;let cp=&r["checkpoint"];let rec=&cp["record"];
 if !r["pending"].is_null()||num(cp,"height")?!=num(&r["chain_checkpoint"],"height")?||text(cp,"genesis")?!=g||text(cp,"membership")?!=h||text(rec,"controller_key")?!=text(&r,"controller_public")?{return Err("sync_and_controller_required");}
 if rec["devices"].get(device).filter(|d|d["revoked_at"].is_null()).is_none(){return Err("device_not_active");}
 let k=key(&r,"controller_private")?;let first=num(cp,"height")?.checked_add(1).ok_or("height_overflow")?;
 let payload=Payload{version:identity::VERSION,chain_id:IDENTITY_CHAIN_ID.into(),genesis_hash:g,identity_id:text(&r,"id")?.into(),sequence:num(rec,"next_sequence")?,valid_from:first,valid_until:first.checked_add(128).ok_or("height_overflow")?,author_key:public_key(&k),operation:Operation::DeviceRevoke{device_key:device.into()}};
 let signature=hex::encode(crypto::sign(&k,&payload.signing_bytes().map_err(|_|"bad_payload")?));let op=SignedOperation{payload,signature,key_proof:None};op.verify_crypto().map_err(|_|"bad_signature")?;r["pending"]=serde_json::to_value(op).map_err(|_|"serialization")?;Ok(r)
}
fn dispatch(v:&Value)->Result<Value>{match text(v,"op")?{
 "generate"=>{let e=random32()?;let m=Mnemonic::from_entropy_in(Language::English,&*e).map_err(|_|"mnemonic_generation_failed")?;Ok(json!({"phrase":m.to_string()}))},
 "enroll"=>enroll(text(v,"phrase")?,text(v,"mode")?),
 "migrate"=>{let old=&v["record"];if num(old,"version")?!=1{return Err("not_legacy");}root_for(old,text(v,"phrase")?)?;enroll(text(v,"phrase")?,text(old,"mode")?)},
 "inspect"=>public(&v["record"]),
 "switch"=>{let mut r=v["record"].clone();validate(&r)?;r["mode"]=json!(mode(text(v,"mode")?)?);Ok(r)},
 "network"=>{network(&v["network"])?;Ok(json!({}))},
 "verify"=>verify(v["record"].clone(),&v["network"],&v["snapshot"],&v["evidence"]),
 "prepare"=>prepare(v["record"].clone(),&v["network"],text(v,"phrase")?,v["recover"].as_bool().unwrap_or(false)),
 "pairing_template"=>pairing_template(&v["record"],text(v,"device")?,text(v,"role")?),
 "approve_pairing"=>approve_pairing(v["record"].clone(),&v["network"],&v["request"]),
 "revoke"=>revoke(v["record"].clone(),&v["network"],text(v,"device")?),
 "pending_id"=>{let r=&v["record"];allowed(r)?;let op:SignedOperation=serde_json::from_value(r["pending"].clone()).map_err(|_|"no_pending")?;Ok(json!({"id":op.operation_id().map_err(|_|"bad_pending")?}))},
 "challenge"=>{let r=&v["record"];validate(r)?;let n=bytes::<32>(text(v,"nonce")?)?;let k=key(r,"device_private")?;let msg=[b"spyder.os.local.challenge.v1\0".as_slice(),&n].concat();let sig=crypto::sign(&k,&msg);if !crypto::verify(&pubkey(&k),&msg,&sig){return Err("challenge_failed");}Ok(json!({"signature":hex::encode(sig)}))},
 _=>Err("unknown_operation")}}
// This boundary accepts only explicit bounded byte slices; it is not a public QML signing API.
fn wipe(v:&mut Value){match v{Value::String(s)=>s.zeroize(),Value::Array(a)=>a.iter_mut().for_each(wipe),Value::Object(o)=>o.values_mut().for_each(wipe),_=>{}}}
#[no_mangle]
pub unsafe extern "C" fn spyder_identity_call(ptr:*const u8,len:usize)->*mut c_char{
    let result=catch_unwind(AssertUnwindSafe(||{
        if ptr.is_null() || len==0 || len>32_000_000{return json!({"ok":false,"error":"input_size"});}
        let input=unsafe{std::slice::from_raw_parts(ptr,len)};
        let mut v=match serde_json::from_slice::<Value>(input){Ok(v)=>v,Err(_)=>return json!({"ok":false,"error":"invalid_json"})};
        let res=dispatch(&v);wipe(&mut v);match res{Ok(d)=>json!({"ok":true,"data":d}),Err(e)=>json!({"ok":false,"error":e})}
    }));
    let mut value=result.unwrap_or_else(|_|json!({"ok":false,"error":"identity_engine_failure"}));
    let s=serde_json::to_string(&value).unwrap_or_else(|_|"{}".into());wipe(&mut value);
    CString::new(s).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}
#[no_mangle]
pub unsafe extern "C" fn spyder_identity_free(ptr:*mut c_char){if !ptr.is_null(){let mut b=unsafe{CString::from_raw(ptr)}.into_bytes_with_nul();b.zeroize();}}
#[cfg(test)] mod tests{use super::*;
fn fixture()->String{format!("{} art",vec!["abandon";23].join(" "))}
#[test]fn identity_compatible(){let a=enroll(&fixture(),"standard").unwrap();let b=enroll(&fixture(),"sovereign").unwrap();assert_eq!(a["id"],"36a9900ad2acddb5903c2974e3656f042cc524e85b7830e4d8fb006ec19303e1");assert_ne!(a["controller_public"],b["controller_public"]);assert_ne!(a["device_public"],b["device_public"]);assert!(a.get("anchor_private").is_none());assert!(allowed(&b).is_err());assert!(public(&a).unwrap().get("controller_private").is_none());}
#[test]fn tamper(){let mut r=enroll(&fixture(),"standard").unwrap();r["controller_proof"]=json!("00".repeat(64));assert!(validate(&r).is_err());}
#[test]fn registration_enrollment_and_certified_resume(){
 use spider_chain::{bft_phase2::{Ballot,Phase2Quorum,Phase2VoteGuard},bft_proposal::SignedProposal,bft_rounds::proposer,consensus::{Validator,VoteGuard},finality_gate::FinalityEvidence,ledger::{Asset,Genesis,Ledger},SPD};
 use std::{collections::BTreeMap,fs};
 let dir=std::env::temp_dir().join(format!("oslab-identity-{}-{}",std::process::id(),hex::encode(&*random32().unwrap())));fs::create_dir(&dir).unwrap();
 let mut ledger=Ledger::from_genesis(Genesis{chain_id:IDENTITY_CHAIN_ID.into(),timestamp_ms:10,assets:vec![Asset{id:SPD.into(),decimals:9,initial_supply:0}],accounts:BTreeMap::new()}).unwrap();
 let keys:Vec<_>=(71..75).map(|n|SigningKey::from_bytes(&[n;32])).collect();
 let set=ValidatorSet::new(ledger.chain_id.clone(),ledger.genesis_hash.clone(),keys.iter().map(|k|Validator{public_key:public_key(k),power:1}).collect()).unwrap();
 let network=json!({"chain_id":IDENTITY_CHAIN_ID,"genesis_hash":set.genesis_hash,"validator_set_hash":set.hash(),"validators":set});
 let mut r=enroll(&fixture(),"standard").unwrap();
 let mut ops=vec![];
 for height in 1..=3 {
   let block=ledger.make_block_with_identity(vec![],ops,10+height).unwrap();
   let nominated=proposer(&set,height,0).unwrap();let signer=keys.iter().find(|k|public_key(k)==nominated).unwrap();
   let proposal=SignedProposal::sign(&set,signer,&VoteGuard::open(dir.join("proposals")).unwrap(),&ledger,0,block.clone()).unwrap();
   let guard=Phase2VoteGuard::open(dir.join("votes")).unwrap();let target=Ballot::Block(block.hash.clone());
   let prevotes=Phase2Quorum{votes:keys.iter().take(3).map(|k|guard.prevote(&set,k,height,0,target.clone()).unwrap()).collect()};
   let precommits=Phase2Quorum{votes:keys.iter().take(3).map(|k|guard.precommit(&set,k,height,0,target.clone(),&prevotes).unwrap()).collect()};
   let e=FinalityEvidence{proposal,prevotes,precommits,view_changes:vec![]};ledger.apply_block(block).unwrap();
   let reg=ledger.identity_registry().unwrap();let snapshot=json!({"height":height,"state_root":reg.state_root(),"snapshot":String::from_utf8(reg.snapshot_bytes().unwrap()).unwrap()});
   r=verify(r,&network,&snapshot,&json!([e])).unwrap();
   if height<3 {r=prepare(r,&network,&fixture(),false).unwrap();ops=vec![serde_json::from_value(r["pending"].clone()).unwrap()];}else{ops=vec![];}
 }
 assert_eq!(r["checkpoint"]["state"],"active");assert_eq!(ledger.fee_pool_spd,0);assert!(ledger.accounts.is_empty());assert!(r["pending"].is_null());
 let mut sovereign=r.clone();sovereign["mode"]=json!("sovereign");assert!(prepare(sovereign,&network,&fixture(),false).is_err());
 let _=fs::remove_dir_all(dir);
}

}
