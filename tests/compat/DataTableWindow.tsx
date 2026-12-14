import {cleanup, mount, signal, Text, View} from "nsh";
import {DataTable, type DataTableRef} from "nsh/base";

const columns = Array.from({length:1000},(_,i)=>({key:String(i),width:100}));
const visible = signal(true), report = signal("pending");
let table!:DataTableRef;
let live=0, high=0;
async function read() {
  const rows=await table.visibleRows(), cols=await table.visibleColumns();
  report.set([rows.start,rows.end,cols.start,cols.end,live,high<=80].join("/"));
}
mount(()=><View>
  <If when={visible()}>
    <DataTable testID="large" ref={r => { if (r) table = r; }} columns={columns}
      style={{width:300,height:120}} headerHeight={20} rowHeight={20}
      rowCount={10000000} dataStart={9999999} data={[{"999":"end"}]}
      onRowPress={e=>report.set([e.row,e.column,e.clicks,e.shift,e.platform].join("/"))}
      onDoublePress={({target})=>report.set(report()+" double "+(target.row??"-")+"/"+(target.column??"-"))}
      onRowActivate={({row})=>report.set(report()+" activate "+row)}
      onColumnPress={e=>report.set("column "+e.column+"/"+e.clicks)}
      renderHeaderCell={c=><Text testID={"h-"+c.key}>{c.title}</Text>}
      renderCell={cell=>{
        high = Math.max(high,++live);
        cleanup(()=>{live--;});
        return <Text testID={"v-"+cell.row+"-"+cell.key}>{cell.text||cell.row+":"+cell.key}</Text>;
      }}/>
  </If>
  <Text testID="read" onPress={read}>Read</Text>
  <Text testID="end" onPress={()=>{table.scrollToRow(9999999,false);table.scrollToColumn("999",false);}}>End</Text>
  <Text testID="home" onPress={()=>{table.scrollToRow(0,false);table.scrollToColumn("0",false);}}>Home</Text>
  <Text testID="remove" onPress={()=>visible.set(false)}>Remove</Text>
  <Text testID="check" onPress={()=>report.set("remaining "+live)}>Check</Text>
  <Text>{report()}</Text>
</View>);
