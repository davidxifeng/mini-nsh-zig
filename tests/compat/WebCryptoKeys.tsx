import {webcrypto} from "crypto";
import {mount,Text,signal} from "nsh";
const status=signal("waiting");
const s=webcrypto.subtle;
async function mustReject(work:Promise<unknown>) {
  if (await work.then(()=>true,()=>false)) throw Error("unexpected key operation");
}
async function run() {
  const input=new Uint8Array([0,251,255,0]).subarray(1,3);
  const message=new Uint8Array([3,2,1]);
  for (const bits of [1,256,384,512]) {
    const algo={name:"HMAC",hash:"SHA-"+bits};
    const key=await s.importKey("raw-secret",input,algo,true,["verify","sign","verify"]);
    const jwk=await s.exportKey("jwk",key);
    if (jwk.kty!=="oct" || jwk.alg!=="HS"+bits || jwk.k!=="-_8" || !jwk.ext ||
        jwk.key_ops?.join()!=="sign,verify") throw Error("bad key export");
    const verifier=await s.importKey("jwk",jwk,algo,false,["verify"]);
    const copy=await s.importKey("jwk",jwk,algo,true,["sign"]);
    jwk.k="AQ";
    jwk.key_ops.length=0;
    if (key.usages.join()!=="sign,verify" || verifier.usages.join()!=="verify") throw Error("shared metadata");
    const signature=await s.sign("HMAC",copy,message);
    if (!await s.verify("HMAC",verifier,signature,message)) throw Error("round trip");
    const raw=await s.exportKey("raw-secret",copy);
    if (new Uint8Array(raw).join()!=="251,255") throw Error("view bounds");
    await mustReject(s.exportKey("jwk",verifier));
    await mustReject(s.sign("HMAC",verifier,message));
  }
  const algo={name:"HMAC",hash:"SHA-256"};
  const good={kty:"oct",alg:"HS256",k:"-_8"};
  for (const bad of [{kty:"RSA"},{alg:"HS384"},{alg:undefined},{ext:false},{key_ops:["verify"]},
    {key_ops:["sign","sign"]},{k:"-_8="},{k:"-_9"},{k:"+/8"},{k:""}]) {
    await mustReject(s.importKey("jwk",{...good,...bad},algo,true,["sign"]));
  }
  await mustReject(s.generateKey({...algo,length:1032},true,["sign"]));
  status.set("HMAC keys passed");
}
run().catch(e=>{console.log(String(e));status.set("failed");});
mount(()=><Text>{status()}</Text>);
