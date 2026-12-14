import {host, mount, resource, signal, Text} from "nsh";

// The watcher writes the next revision to a private copy.
const round=String("first");
const screen=signal("opening");
const load=resource(async ({signal})=>{
  const response=await fetch(String(host.params.base)+"/api/watch/"+round,{signal});
  let count=0;
  await response.body!.pipeTo(new WritableStream({
    write(chunk) {
      for (const byte of chunk) {
        if (byte!==(round==="first"?65:67)+count++) throw Error("wrong body for "+round);
        screen.set(round+" "+count);
      }
    }
  }));
  return round+" complete "+count;
});
mount(()=><Text>{load.error() ? String(load.error()) : load() ?? screen()}</Text>);
if (round==="broken") throw Error("reject staged stream");
