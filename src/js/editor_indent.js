// Commands operate on buffer offsets. Collect one transaction for all
// cursors, so undo restores the selection directions as well as the text.
const editorBrackets = {"(":")","[":"]","{":"}"};
const editorLanguages = new Map();
function editorLanguage(names,tab,comment,rule="",hard=false) {
  const config = {tab,comment,rule,hard};
  for (const name of names.split(" ")) editorLanguages.set(name,config);
}
editorLanguage("js javascript node mjs cjs ts typescript mts cts json jsonc json5 jsonl geojson webmanifest .babelrc .eslintrc .prettierrc composer.lock pipfile.lock dart scala proto protobuf scss sass less",2,"//");
editorLanguage("tsx jsx typescriptreact javascriptreact",2,"//","jsx");
editorLanguage("css",2,"");
editorLanguage("html htm vue svelte",2,"","html");
editorLanguage("xml svg plist xsl xhtml xaml xslt",2,"","xml");
editorLanguage("md markdown mdown mkd mkdn mdx gfm",2,"","markdown");
editorLanguage("py python python3 pyw pyi py3",4,"#","python");
editorLanguage("yaml yml .clang-format .clangd",2,"#","yaml");
editorLanguage("rb ruby rake gemspec ru erb gemfile rakefile podfile fastfile vagrantfile brewfile",2,"#","ruby");
editorLanguage("lua",2,"--","lua");
editorLanguage("shell sh bash zsh ksh ash shellscript shell-script console .bashrc .zshrc .profile .bash_profile .zprofile .zshenv .envrc pkgbuild",2,"#","shell");
editorLanguage("make makefile gnumakefile makefile.am makefile.in mk mak",4,"#","make",true);
editorLanguage("go golang",4,"//","",true);
editorLanguage("rs rust zig c h c++ cpp cc hpp cxx hxx m mm objective-c objc swift cs csharp c# java kotlin kt kts php phtml",4,"//");
editorLanguage("toml dockerfile docker containerfile powershell ps1 perl pl fish julia jl",4,"#");
editorLanguage("elixir ex exs r graphql gql nix tf terraform tfvars",2,"#");
editorLanguage("clojure clj cljs cljc edn",2,";");
editorLanguage("haskell hs ocaml ml mli",2,"--");
editorLanguage("sql",4,"--");
editorLanguage("diff udiff patch rej",4,"","diff");
function editorLanguageFor(input) {
  const file = (input ?? "").trim().toLowerCase().split(/[\\/]/).pop();
  const ext = file.split(".").pop();
  const language = editorLanguages.get(file) ?? editorLanguages.get(ext);
  if (!language) return {tab:4,comment:"",rule:"plain",quotes:0};
  // Quote bits are double, single, backtick. Plain text only pairs brackets.
  const script = /^(js|javascript|node|mjs|cjs|ts|typescript|mts|cts|jsx|tsx|javascriptreact|typescriptreact|php|phtml)$/.test(ext);
  const quotes = language.rule === "markdown" ? 5 :
    /^(rs|rust|zig|json|jsonc|json5|jsonl|geojson|webmanifest|babelrc|eslintrc|prettierrc|graphql|gql|haskell|hs|ocaml|ml|mli|clojure|clj|cljs|cljc|edn|nix|tf|terraform|tfvars)$/.test(ext) ? 1 :
    script || language.rule === "shell" || /^(go|golang|vue|svelte|sql)$/.test(ext) ? 7 : 3;
  const word = script ? "$" : /^(ruby|elixir|rb|ex|exs)$/.test(ext) ? "?!" :
    /^(css|html|vue|svelte)$/.test(ext) ? "-" : "";
  return {...language,quotes,word};
}
function editorCode(raw,language) {
  const {comment,rule} = language;
  if (comment) {
    let quote = "";
    for (let i=0; i<raw.length; i++) {
      const c = raw[i];
      if (quote) {
        if (c === "\\") ++i;
        else if (c === quote) quote = "";
      } else if (raw.startsWith(comment,i)) {
        raw = raw.slice(0,i);
        break;
      } else if (c === '"' || (c === "'" && (language.quotes & 2)) || (c === "\x60" && (language.quotes & 4))) quote = c;
    }
  }
  let code = raw.trim();
  const html = rule === "html" || rule === "xml" || rule === "markdown";
  const close = html ? "-->" : "*/";
  if ((html || comment === "//") && code.endsWith(close)) {
    const i = code.lastIndexOf(html ? "<!--" : "/*",code.length-close.length-1);
    if (i >= 0) code = code.slice(0,i).trimEnd();
  }
  return code;
}
function editorExtraIndent(raw,language,above) {
  const {rule} = language;
  if (rule === "diff") return false;
  const code = above ? raw.trim() : editorCode(raw,language);
  if (above) {
    if (/^[)\]}]/.test(code)) return true;
    switch (rule) {
      case "python": return /^(else|elif|except|finally)\b/.test(code);
      case "ruby": return /^(end|else|elsif|when|in|rescue|ensure)\b/.test(code);
      case "lua": return /^(end|else|elseif|until)\b/.test(code);
      case "shell": return /^(fi|done|esac|else|elif)\b/.test(code);
      case "jsx": case "html": case "xml": return /^(<\/|\/>)/.test(code);
    }
    return false;
  }
  if (/[({\[]$/.test(code)) return true;
  switch (rule) {
    case "python": return code.endsWith(":");
    case "yaml": return /(?:^-$| -$|:$|(?:^-|\s-|:)\s*[|>][+0-9-]*$)/.test(code);
    case "ruby": return /\bdo(?:\s*\|[^|]*\|)?$/.test(code) ||
      (/^(def|class|module|if|unless|while|until|for|case|begin|else|elsif|when|in|rescue|ensure)\b/.test(code)
       && !/\bend$/.test(code) && !/^def\b(?:[^(]*|\S.*\)) = /.test(code));
    case "lua": return /\b(then|do|else|repeat)$/.test(code) || (code.endsWith(")") && /\bfunction\b/.test(code));
    case "shell": return /\b(then|do|else|in)(?:\s*;;)?$/.test(code) || (code.endsWith(")") && !code.includes("(") && code[0] !== "$");
    case "make": return !/^\s/.test(raw) && /^[^=:]+:(?!:?=)/.test(code);
    case "jsx": case "html": case "xml": {
      const i = code.lastIndexOf("<");
      if (i < 0 || (i && /[\w$.]/.test(code[i-1])) || /[=\-/]>$/.test(code)) return false;
      const tag = code.slice(i);
      if (tag === "<>") return rule === "jsx";
      const name = /^<([\w.:-]+)(?:\s.*)?>$/.exec(tag)?.[1];
      return !!name && (rule !== "html" || !/^(area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)$/i.test(name));
    }
    default: return false;
  }
}

function editorIndent(command,buffer,selection,options,edit) {
  const {lines,value,row} = buffer;
  const {tab,hard,language,autoIndent} = options;
  const unit = hard ? "\t" : " ".repeat(tab);
  const end = line => line+1 < lines.length ? lines[line+1]-1 : value.length;
  const changes = [];
  if (command === "outdent" || (command === "indent" && selection.some(([a,b]) => row(a) !== row(b)))) {
    const touched = new Set();
    for (const [a,b] of selection) {
      const first = row(Math.min(a,b)), last = row(Math.max(a,b));
      for (let i=first; i<=last; ++i) {
        const at = lines[i];
        if ((i !== first && at === Math.max(a,b)) || at === end(i) || touched.has(i)) continue;
        touched.add(i);
        if (command === "indent") changes.push([at,at,unit]);
        else {
          let n = 0;
          if (value[at] === "\t") n = 1;
          else while (n < tab && value[at+n] === " ") ++n;
          if (n) changes.push([at,at+n,""]);
        }
      }
    }
    edit(changes,move => selection.map(([a,h]) => [move(a,a<h),move(h,h<a)]));
    return;
  }
  const next = [], sorted = selection.map(([a,h],i) => [Math.min(a,h),Math.max(a,h),i]).sort((a,b) => a[0]-b[0]);
  let delta = 0, previous = -1, lastStart = -1;
  for (let [a,b,index] of sorted) {
    const above = command === "newlineAbove";
    if (above || command === "newlineBelow") {
      const line = row(selection[index][1]);
      a = b = above ? lines[line] : end(line);
    }
    if (a < previous || a === lastStart) continue;
    previous = b;
    lastStart = a;
    const line = row(a);
    const before = value.slice(lines[line],above ? end(line) : a);
    let text = unit, cursor;
    if (command === "indent") {
      if (!hard) {
        let col = 0;
        for (const c of before) col += c === "\t" ? tab-col%tab : 1;
        text = unit.slice(col%tab);
      }
      cursor = text.length;
    } else {
      const indent = autoIndent ? /^[ \t]*/.exec(before)[0] : "";
      const open = before.trimEnd().at(-1);
      const between = autoIndent && command === "newline" && language.rule !== "diff" &&
        editorBrackets[open] != null && editorBrackets[open] === value[b];
      const extra = autoIndent && (between || editorExtraIndent(before,language,above));
      const prefix = indent + (extra ? unit : "");
      text = above ? prefix+"\n" : "\n"+prefix+(between ? "\n"+indent : "");
      cursor = prefix.length+(above ? 0 : 1);
    }
    changes.push([a,b,text]);
    const at = a+delta+cursor;
    next[index] = [at,at];
    delta += text.length-(b-a);
  }
  edit(changes,next.filter(Boolean));
}
