// The plain read returns the platform copy directly. Only a formatted
// read locates that copy in the document and visits the intersecting runs.
function selectionRange(plain,copy,start) {
  function locate(text,part) {
    if (!part) return;
    if (start!=null && text.startsWith(part,start)) return [start,start+part.length];
    let best=-1;
    for (let i=text.indexOf(part);i>=0;i=text.indexOf(part,i+1)) {
      if (best>=0 && Math.abs(i-start)>=Math.abs(best-start)) break;
      best=i;
      if (start==null || i>=start) break;
    }
    if (best>=0) return [best,best+part.length];
  }
  const bare=copy.replace(/^(?:[•◦▪☐☑]|\d+\.) *(?:\t| )/gm,"");
  for (const part of [copy,bare]) {
    const exact=locate(plain,part);
    if (exact) return exact;
  }
  // Native paragraph spacing can change the number of copied breaks.
  const offsets=[];
  const folded=plain.replace(/\s+|\S+/g,(run,i)=>{
    const s=/^\s/.test(run)?" ":run;
    for (let j=0;j<s.length;j++) offsets.push(i+j);
    return s;
  });
  offsets.push(plain.length);
  for (const part of [copy,bare]) {
    const span=locate(folded,part.replace(/\s+/g," "));
    if (span) return span.map(i=>offsets[i]);
  }
}

function formatSelection(props,blocks,reported,format) {
  const html=format==="html";
  const escape=s=>html ? richEscape(s) : s.replace(/[\\\x60*_\[\]<>#~|$]/g,"\\$&");
  const plain=TextView.plainText({blocks});
  const range=selectionRange(plain,reported.text,reported.start);
  if (!range) return html ? "<p>"+escape(reported.text)+"</p>" : escape(reported.text);
  const [from,to]=range;
  if (!plain.slice(0,from).trim() && !plain.slice(to).trim() && props[format]!=null) return props[format];
  const touches=(pos,n)=>pos<to && pos+n>from;
  const piece=(s,pos)=>s.slice(Math.max(0,from-pos),to-pos);
  const tag=(name,body,attrs="")=>"<"+name+attrs+">"+body+"</"+name+">";
  const tags={strong:"strong",emphasis:"em",strikethrough:"del",underline:"u",highlight:"mark",
    superscript:"sup",subscript:"sub",small:"small",keyboard:"kbd",code:"code"};
  function inline(n,pos,value) {
    const body=n.content ? inlines(n.content,pos) : escape(piece(value,pos));
    if (n.type==="break") return html?"<br>":"\\\n";
    if (n.type==="textStyle" && n.color && /^(?:#[0-9a-f]{3,8}|[a-z]+|(?:rgb|hsl)a?\([\d.,% ]+\))$/i.test(n.color))
      return tag("span",body,' style="color: '+n.color+'"');
    if (n.type==="link" || n.type==="image") {
      const pic=n.type==="image", url=richURL(pic?n.src:n.url);
      if (!url) return body;
      if (html) {
        const title=n.title?' title="'+richEscape(n.title)+'"':"";
        return pic ? '<img src="'+richEscape(url)+'" alt="'+richEscape(n.alt??"")+'"'+title+'>'
          : tag("a",body,' href="'+richEscape(url)+'"'+title);
      }
      const title=n.title?' "'+n.title.replaceAll('"','\\"')+'"':"";
      return (pic?"!":"")+"["+body+"]("+(/[ ()]/.test(url)?"<"+url+">":url)+title+")";
    }
    if (!html) {
      const mark={strong:"**",emphasis:"*",strikethrough:"~~"}[n.type];
      if (mark) return mark+body+mark;
      if (n.type==="code") {
        const code=piece(value,pos), ticks=code.includes("`")?"``":"`";
        const pad=/^`|`$/.test(code)?" ":"";
        return ticks+pad+code+pad+ticks;
      }
      if (n.type==="math") return "$"+n.tex+"$";
      if (n.type==="footnoteReference") return "[^"+n.label+"]";
    }
    return tags[n.type] ? tag(tags[n.type],body) : body;
  }
  function inlines(nodes,pos) {
    let out="";
    for (const n of nodes) {
      const value=inlineText([n]);
      if (touches(pos,value.length)) out+=inline(n,pos,value);
      pos+=value.length;
    }
    return out;
  }
  function block(b,pos,text) {
    if (b.type==="list") {
      const items=[];
      let first;
      for (let i=0;i<b.items.length;i++) {
        const item=b.items[i], value=item.children.map(blockText).join("\n");
        if (touches(pos,value.length)) {
          first??=i;
          const body=sequence(item.children,pos,1);
          const task=item.checked==null?"":html?'<input type="checkbox"'+(item.checked?" checked":"")+' disabled> ':item.checked?"[x] ":"[ ] ";
          items.push(html?tag("li",task+body):(b.ordered?(i+(b.start??1))+". ":"- ")+task+body.replaceAll("\n","\n  "));
        }
        pos+=value.length+1;
      }
      const start=(first??0)+(b.start??1);
      return html ? tag(b.ordered?"ol":"ul",items.join(""),b.ordered && start!==1?' start="'+start+'"':"") : items.join("\n");
    }
    if (b.type==="blockquote") {
      const body=sequence(b.children,pos,2);
      return html ? tag("blockquote",body) : body.replace(/^/gm,"> ");
    }
    if (b.type==="codeBlock") {
      const body=piece(text,pos);
      return html ? tag("pre",tag("code",richEscape(body))) : "```"+(b.language??"")+"\n"+body+"\n```";
    }
    if (b.type==="math" && !html) return "$$\n"+b.tex+"\n$$";
    const body=b.content ? inlines(b.content,pos) : escape(piece(text,pos));
    if (b.type==="heading") return html ? tag("h"+b.level,body) : "#".repeat(b.level)+" "+body;
    return html ? tag("p",body) : body;
  }
  function sequence(nodes,pos,sep) {
    const out=[];
    for (let i=0;i<nodes.length;i++) {
      if (i && (sep===1 || pos)) pos+=sep;
      if (pos>=to) break;
      const b=nodes[i], text=blockText(b);
      if (touches(pos,text.length)) out.push(block(b,pos,text));
      pos+=text.length;
    }
    return out.join(html?"\n":"\n\n");
  }
  return sequence(blocks,0,2);
}
