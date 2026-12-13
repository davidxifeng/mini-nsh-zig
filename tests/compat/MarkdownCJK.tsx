import { View, mount, signal } from "nsh";
import { TextView } from "nsh/base";

function check(input:string,url:string,tail:string) {
  const b=TextView.parse(input).blocks[0];
  if (b.type!=="paragraph" || b.content[0]?.type!=="link" || b.content[0].url!==url ||
      (tail && (b.content[1]?.type!=="text" || b.content[1].text!==tail))) throw Error(input);
}
check("https://example.com。下一句","https://example.com","。下一句");
check("https://example.com中文","https://example.com","中文");
check("https://example.com/wiki/韓国語，続き","https://example.com/wiki/韓国語","，続き");
check("[visit](https://example.com/あ。)","https://example.com/あ。","");
const code="**涨幅：**5% https://example.com。";
if (TextView.plainText(TextView.parse("`"+code+"`"))!==code) throw Error("literal");
const changed=signal(false);
const text="**涨幅：**5%\n\nhttps://example.com。🍎\n\nline\n\n";
mount(()=><View testID="change" onPress={()=>changed.set(true)}>
  <TextView options={{streaming:true}} markdown={text+(changed()?"finished":"")}/>
</View>);
