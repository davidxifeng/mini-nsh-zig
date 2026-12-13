import { Notifications, Text, mount, signal } from "nsh";
const count = signal(0);
function denied(e:any) {
  if (e.code!=="ERR_ACCESS_DENIED" || e.permission!=="notifications" || e.resource!=="") throw e;
  count.update(n=>n+1);
}
try { Notifications.on("press",()=>{}); } catch (e) { denied(e); }
for (const op of [Notifications.permission(), Notifications.requestPermission(), Notifications.show({id:"a",title:"Alert"}),
    Notifications.close("a"), Notifications.closeAll(), Notifications.setBadge(1)]) op.catch(denied);
mount(()=><Text>Denied {count()}</Text>);
