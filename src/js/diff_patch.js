// Read unified patch excerpts without accessing the named files. Indices in
// the two joined texts are independent of the file's printed line numbers.
function diffName(name,prefix) {
  if (name.startsWith('"')) {
    name=name.slice(1,-1).replace(/\\(?:[0-7]{3}|.)/g,s=>{
      if (s.length===4) return String.fromCharCode(parseInt(s.slice(1),8));
      return ({n:"\n",r:"\r",t:"\t",a:"\x07",b:"\b",f:"\f",v:"\v"})[s[1]]??s[1];
    });
    if (/[^\x00-\x7f]/.test(name)) {
      try {name=decodeURIComponent(name.replace(/[%\x80-\xff]/g,c=>"%"+c.charCodeAt(0).toString(16)));} catch {}
    }
  }
  if (name==="/dev/null") return null;
  return prefix && name.startsWith(prefix)?name.slice(prefix.length):name;
}
function diffParse(text) {
  const lines=text.split("\n"),files=[];
  if (lines[lines.length-1]==="") lines.pop();
  let f;
  function start(git) {
    files.push(f={git,old:[],new:[],headers:[],binary:false});
  }
  const clean=s=>s.endsWith("\r")?s.slice(0,-1):s;
  for (let i=0;i<lines.length;i++) {
    const s=clean(lines[i]);
    if (s.startsWith("diff --git ")) {
      start(true);
      const names=/^("(?:\\.|[^"\\])*"|.+?) ("(?:\\.|[^"\\])*"|b\/.*)$/.exec(s.slice(11));
      if (names) {f.a=diffName(names[1],"a/");f.b=diffName(names[2],"b/");}
    } else if (s.startsWith("--- ") && lines[i+1]?.startsWith("+++ ")) {
      if (!f?.git || f.headers.length) start(false);
      f.a=diffName(s.slice(4).split("\t")[0],f.git?"a/":null);
      f.b=diffName(clean(lines[++i]).slice(4).split("\t")[0],f.git?"b/":null);
    } else if (s.startsWith("@@ ")) {
      if (!f) start(false);
      const header=/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$/.exec(s);
      if (!header) throw Error("bad header on line "+(i+1));
      let a=Number(header[2]??1),b=Number(header[4]??1);
      if (![a,b,+header[1],+header[3]].every(Number.isSafeInteger)) throw Error("invalid range on line "+(i+1));
      f.headers.push({old:f.old.length,new:f.new.length,a:Math.max(1,+header[1]+(a===0)),b:Math.max(1,+header[3]+(b===0)),text:header[5].trim()});
      while (a || b) {
        const raw=lines[++i],tag=raw?.[0];
        if (raw==null || raw!=="" && raw!=="\r" && !" +-".includes(tag)) throw Error("incomplete hunk on line "+(i+1));
        const noBreak=lines[i+1]?.startsWith("\\");
        if (noBreak) i++;
        const line=(raw==="\r"?raw:raw.slice(1))+(noBreak?"":"\n");
        if (tag!=="+") {f.old.push(line);a--;}
        if (tag!=="-") {f.new.push(line);b--;}
        if (a<0 || b<0) throw Error("invalid line count on line "+(i+1));
      }
    } else if (f?.git && !f.headers.length) {
      if (s.startsWith("new file mode ")) f.a=null;
      else if (s.startsWith("deleted file mode ")) f.b=null;
      else if (s.startsWith("Binary files ") || s==="GIT binary patch") f.binary=true;
      else {
        const move=/^(rename|copy) (from|to) (.+)$/.exec(s);
        if (move) {
          f.status=move[1]==="rename"?"renamed":"copied";
          f[move[2]==="from"?"a":"b"]=diffName(move[3]);
        }
      }
    }
  }
  return files;
}
function diffPatch(patch,ignore,collapsed) {
  const sections=[],hunks=[],joined={old:[],new:[]},numbers={old:[],new:[]};
  const stats={added:0,deleted:0,hunks:0};
  let files;
  try {files=diffParse(patch);} catch(e) {console.warn("DiffView: "+e.message);files=[];}
  let gap=0;
  for (const f of files) {
    const local=diffTexts(f.old.join(""),f.new.join(""),ignore);
    const index=sections.length,path=f.b??f.a??"";
    const file={index,path,status:f.a==null && f.b!=null?"added":f.b==null && f.a!=null?"deleted":f.status??"modified",
      binary:f.binary,firstHunk:hunks.length,collapsed:collapsed.has(path),...local.stats};
    if (f.status) file.oldPath=f.a;
    const section={file,local,headers:f.headers,gap};
    for (const side of ["old","new"]) {
      const list=numbers[side],field=side==="old"?"a":"b";
      section[side]=list.length;
      let header=0,number=1;
      for (let i=0;i<local[side].length;i++) {
        while (header<f.headers.length && f.headers[header][side]<=i) number=f.headers[header++][field];
        list.push(number++);
      }
      const text=local[side].value;
      if (text) joined[side].push(text.endsWith("\n")?text:text+"\n");
    }
    sections.push(section);
    for (const h of local.hunks) hunks.push({...h,index:hunks.length,file:index});
    gap+=f.headers.length;
    for (const key of ["added","deleted","hunks"]) stats[key]+=local.stats[key];
  }
  return {old:diffSide(joined.old.join("")),new:diffSide(joined.new.join("")),sections,hunks,stats,patch,ignore,numbers};
}
function diffInfo(model,side,line) {
  const list=model.sections;
  if (!list) return {side,line,number:line+1};
  let low=0,high=list.length;
  while (low<high) {
    const mid=(low+high)>>>1;
    if (list[mid][side]<=line) low=mid+1; else high=mid;
  }
  return {side,line,number:model.numbers[side][line],file:low-1};
}
function diffFileRows(model,split,show) {
  const rows=[];
  for (const f of model.sections) {
    if (show || model.sections.length>1) rows.push({file:f.file});
    if (f.file.collapsed) continue;
    const local=diffRows(f.local,split,0,true,new Map());
    let i=0,a=0,b=0;
    for (const row of local) {
      while (i<f.headers.length && f.headers[i].old<=a && f.headers[i].new<=b) {
        rows.push({separator:{gap:f.gap+i,first:i===0,last:false,lines:0,header:f.headers[i].text}});
        i++;
      }
      if (row.old!=null) {row.old+=f.old;a++;}
      if (row.new!=null) {row.new+=f.new;b++;}
      if (row.h) row.h=model.hunks[row.h.index+f.file.firstHunk];
      if (row.actions) row.actions=row.h;
      if (row.link && (split || row.old!=null)) {row.link.old+=f.old;row.link.new+=f.new;}
      rows.push(row);
    }
  }
  return rows;
}
