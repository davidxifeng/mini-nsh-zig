import { mount, signal, View } from "nsh";
import { TextView } from "nsh/base";

const parse=TextView.parseHtml;
function eq(a: unknown,b: unknown) {
  if (JSON.stringify(a)!==JSON.stringify(b)) throw Error(JSON.stringify({a,b}));
}
const page=parse("<title>skip</title><main><h1>Part A</h1><h2>Part A</h2><p>A &amp; B<p>C &lt; D"+
  "<span hidden>no</span><span aria-hidden=true>skip</span><b style='DISPLAY:none'>hide</b>"+
  "<script>throw Error(1)</script><style>no</style><template>later</template></main>");
eq(TextView.plainText(page),"Part A\n\nPart A\n\nA & B\n\nC < D");
eq(page.blocks.slice(0,2).map(b=>b.type==="heading" && b.anchor),["part-a","part-a-1"]);
const runs=parse("<p>\n   a \t\n b  <em> c </em>  d<br> e</p><center><p>A</p></center><p align=right>B");
eq(TextView.plainText(runs),"a b c d\ne\n\nA\n\nB");
eq(runs.blocks.map(b=>b.type==="paragraph" && b.align),[undefined,"center","right"]);
const list=parse("<ol start=2><li><input type=checkbox checked> Yes<li>No</ol><pre><code class=language-js>a\n b\n</code></pre>");
eq(TextView.plainText(list),"Yes\nNo\n\na\n b");
const [items,code]=list.blocks;
eq(items.type==="list" && [items.start,items.items[0].checked],[2,true]);
eq(code.type==="codeBlock" && code.language,"js");
const grid=parse("<table><tr><th colspan=2>Name<tr><td>A<td align=right>B</table>").blocks[0];
eq(grid.type==="table" && [grid.head[0].colspan,grid.align],[2,["none","right"]]);
eq(TextView.plainText({blocks:[grid]}),"Name\nA\tB");
const img=parse("<p><img src='asset:/image.png' alt='Flower' width=50% style='height:20px'></p>").blocks[0];
const image=img.type==="paragraph" && img.content[0];
eq(image && image.type==="image" && [image.alt,image.width,image.height],["Flower","50%",20]);
let limited=false;
try { parse("<b>".repeat(130)+"too deep") } catch(e) { limited=e instanceof RangeError }
eq(limited,true);
const changed=signal(false);
mount(()=><View>
  <TextView testID="html" html={changed()?"<p>new body</p>":"<p style='text-align:right'>A <strong><font color='#11aa22'>green</font></strong></p>"} />
  <TextView html="<a href='no'>hidden link</a> <img alt='fallback' src='a'>" options={{links:false,images:false}}/>
  <View testID="change" onPress={()=>changed.set(true)}/>
</View>);
