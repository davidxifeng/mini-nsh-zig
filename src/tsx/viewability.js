import { cleanup as __nsh_clean_viewable } from "nsh";
function __nsh_viewable(id, notify, config) {
  if (typeof notify !== "function") return;
  let first = 0, end = 0, timer;
  const delay = config?.minimumViewTime;
  if (delay > 0) __nsh_clean_viewable(() => clearTimeout(timer));
  __rt.observeList(id, config, (a,b,items,keyOf) => {
    function report() {
      if (first === a && end === b) return;
      const data = items(), count = data?.length ?? 0;
      const viewableItems = [], changed = [];
      function token(index, isViewable) {
        const item = Array.isArray(data) ? data[index] : data.at(index);
        const key = keyOf ? keyOf(item,index) : String(item?.key ?? item?.id ?? index);
        return {item,key,index,isViewable};
      }
      for (let i = a; i < b && i < count; i++) {
        const row = token(i,true);
        viewableItems.push(row);
        if (i < first || i >= end) changed.push({...row});
      }
      for (let i = first; i < end && i < count; i++)
        if (i < a || i >= b) changed.push(token(i,false));
      first = a;
      end = b;
      notify({viewableItems,changed});
    }
    if (delay > 0) {
      clearTimeout(timer);
      timer = setTimeout(report, delay);
    } else report();
  });
}
