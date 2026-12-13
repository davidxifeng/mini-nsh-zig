function dateFormats({Format, states, part, literal, join, choice, int, zones, localZone, english}) {
  const pad = n=>String(n).padStart(2,"0");
  const numeric = ["numeric","2-digit"];
  const named = ["short","long","narrow"];
  const styles = ["short","medium","long","full"];
  const northAmerica = {EST:"Eastern",EDT:"Eastern",PST:"Pacific",PDT:"Pacific",
    CDT:"Central",CST:"Central",MST:"Mountain",MDT:"Mountain",AST:"Atlantic",ADT:"Atlantic"};

  // Past the last TZif transition, most zones with daylight time use an
  // M.month/week/weekday rule. Its time is local to the preceding offset.
  function seconds(value) {
    const [h,m=0,s=0] = value.replace(/^[+-]/,"").split(":").map(Number);
    return (value.startsWith("-")?-1:1)*(h*3600+m*60+s);
  }
  function transition(rule,year,before) {
    const [date,time="2"] = rule.split("/");
    const [month,week,weekday] = date.slice(1).split(".").map(Number);
    const first = new Date(Date.UTC(year,month-1,1));
    let day = 1 + (weekday-first.getUTCDay()+7)%7 + (week-1)*7;
    if (day > new Date(Date.UTC(year,month,0)).getUTCDate()) day -= 7;
    return Date.UTC(year,month-1,day)/1000 + seconds(time) - before;
  }
  function future(rule) {
    if (!rule) return;
    const match = /^(<[^>]+>|[A-Za-z]+)([-+\d:]+)(<[^>]+>|[A-Za-z]+)([-+\d:]*),(M[^,]+),(M[^,]+)$/.exec(rule);
    if (!match) return;
    const base = -seconds(match[2]);
    const summer = match[4] ? -seconds(match[4]) : base+3600;
    const plain = [base, match[1].replace(/[<>]/g,"")];
    const dst = [summer, match[3].replace(/[<>]/g,"")];
    let previous, start, end;
    return t=>{
      const year = new Date(t*1000).getUTCFullYear();
      if (year !== previous) {
        previous=year;
        start=transition(match[5],year,base);
        end=transition(match[6],year,summer);
      }
      return (start<end ? t>=start && t<end : t>=start || t<end) ? dst : plain;
    };
  }
  function resolveZone(value) {
    const local = localZone();
    const name = value===undefined ? local : String(value);
    if (/^(?:etc\/)?(?:UTC|GMT|UCT|Z)$/i.test(name)) return {name:"UTC",at:()=>[0,"UTC"]};
    const match = /^([+−-])(\d\d)(?::?(\d\d))?$/.exec(name);
    if (match && +match[2]<24 && +(match[3]||0)<60) {
      const sign = match[1]==="+" ? 1 : -1;
      const m = +match[2]*60 + +(match[3]||0);
      return {name:(sign<0 && m?"-":"+") + match[2]+":"+(match[3]||"00"),at:()=>[sign*m*60]};
    }
    if (local.toLowerCase()===name.toLowerCase())
      return {name:local,at:ms=>[-new Date(ms).getTimezoneOffset()*60]};
    const zone = zones.find(z=>z.name.toLowerCase()===name.toLowerCase());
    if (!zone) throw new RangeError("Invalid time zone specified: "+name);
    const table = zone.transitions, after = future(zone.rule);
    return {name:zone.name,at(ms) {
      const t = ms / 1000;
      if (after && (!table.length || t>table.at(-1)[0])) return after(t);
      let lo=0, hi=table.length;
      while (lo<hi) {
        const mid=(lo+hi)>>>1;
        if (table[mid][0]<=t) lo=mid+1; else hi=mid;
      }
      return zone.types[lo===0 ? 0 : table[lo-1][1]];
    }};
  }
  function zoneText(state,offset,abbr) {
    if (state.zone.name==="UTC") return "UTC";
    const style = state.fields.timeZoneName;
    if (abbr && ["short","shortGeneric","longGeneric"].includes(style)) return abbr;
    if (style==="long" && state.zone.name.startsWith("America/") && northAmerica[abbr])
      return northAmerica[abbr] + (abbr[1]==="D" ? " Daylight Time" : " Standard Time");
    if (!offset) return "GMT";
    const long = style.startsWith("long"), h = Math.floor(Math.abs(offset)/60), m = Math.abs(offset)%60;
    return "GMT"+(offset<0?"-":"+")+(long?pad(h):h)+(long||m?":"+pad(m):"");
  }
  function fields(options,defaults,dates) {
    const f = {};
    const date = choice(options.dateStyle,styles);
    const time = choice(options.timeStyle,styles);
    for (const key of ["year","month","day","weekday","hour","minute","second"]) {
      if (options[key]===undefined) continue;
      f[key] = choice(options[key],key==="weekday"?named:key==="month"?numeric.concat(named):numeric);
    }
    if (options.fractionalSecondDigits!==undefined)
      f.fractionalSecondDigits=int(options.fractionalSecondDigits,1,3);
    const zone = choice(options.timeZoneName,["long","short","longOffset","shortOffset","longGeneric","shortGeneric"]);
    if (date || time) {
      if (Object.keys(f).length || zone) throw new TypeError("Cannot combine fields and date or time styles");
      if (date) {
        f.year=date==="short" && dates.shortYear2digit ? "2-digit":"numeric";
        f.month=date==="short"?"numeric":date==="medium"?"short":"long";
        f.day="numeric";
        if (date==="full") f.weekday="long";
      }
      if (time) {
        f.hour=f.minute="numeric";
        if (time!=="short") f.second="numeric";
        if (time==="long" || time==="full") f.timeZoneName=time==="long"?"short":"long";
      }
    } else {
      if (!Object.keys(f).length) {
        if (defaults!=="time") f.year=f.month=f.day="numeric";
        if (defaults!=="date") f.hour=f.minute=f.second="numeric";
      }
      if (zone) f.timeZoneName=zone;
    }
    return f;
  }
  function dateParts({ctx,fields:f,o},d) {
    const dates=ctx.dates, names=dates.names || english().dates.names;
    const year=d.getUTCFullYear()+(o.calendar==="buddhist"?543:0);
    const month=d.getUTCMonth();
    const text=named.includes(f.month);
    const template = (text && ((f.month==="long" && dates.textLong) || dates.text)) ||
      (o.dateStyle==="short" && dates.short) || dates.numeric;
    const chosen=template.filter(([key])=>f[key]);
    const parts=[];
    for (const [i,[key,sep]] of chosen.entries()) {
      const value = key==="month"?month+1:key==="year"?year:d.getUTCDate();
      let label;
      if (key==="month" && text && dates.text) {
        if (f.month==="long")
          label = (chosen.length===1 && names.monthsAlone?.[month]) || names.months[month];
        else if (f.month==="short") label=names.monthsShort[month];
        else label=names.monthsNarrow?.[month] || [...names.monthsShort[month]][0]?.toUpperCase();
      }
      parts.push(part(key,label || ctx.write(f[key]==="2-digit"?pad(value%100):String(value))));
      const separator = i+1<chosen.length ? sep :
        dates.cjk && !(label && chosen.length===1) ? sep.replace(/[ \-/,]+$/,"") : "";
      if (separator) parts.push(literal(separator));
    }
    if (f.weekday) {
      const day=d.getUTCDay();
      let name=f.weekday==="long"?names.weekdays[day]:names.weekdaysShort[day];
      if (f.weekday==="narrow") name=[...name][0];
      if (!parts.length) name=name.replace(/^\((.*)\)$/,"$1");
      const weekday=part("weekday",name);
      if (!parts.length) parts.push(weekday);
      else if (dates.weekdayFirst) parts.unshift(weekday,literal(dates.weekdaySep));
      else parts.push(literal(dates.weekdaySep),weekday);
    }
    return parts;
  }
  function timeParts(state,d,offset,abbr) {
    const {ctx,fields:f,o}=state, dates=ctx.dates;
    const parts=[];
    const hour=d.getUTCHours();
    if (f.hour) {
      const h=o.hour12 ? hour%12 || (o.hourCycle==="h12"?12:0) : hour || (o.hourCycle==="h24"?24:0);
      const padded=f.hour==="2-digit" || (!o.hour12 && dates.padHour24 && f.minute);
      parts.push(part("hour",ctx.write(padded?pad(h):String(h))));
    }
    for (const key of ["minute","second"]) if (f[key]) {
      if (parts.length) parts.push(literal(":"));
      const n=key==="minute"?d.getUTCMinutes():d.getUTCSeconds();
      const padded=f[key]==="2-digit" || (key==="minute"?f.hour:f.minute);
      parts.push(part(key,ctx.write(padded?pad(n):String(n))));
    }
    if (f.fractionalSecondDigits) {
      if (parts.length) parts.push(literal(ctx.numbers.decimal));
      parts.push(part("fractionalSecond",ctx.write(String(d.getUTCMilliseconds()).padStart(3,"0").slice(0,f.fractionalSecondDigits))));
    }
    const suffix=f.hour && !f.minute && !f.second && dates.hourSuffix;
    if (f.hour && o.hour12) {
      const period=part("dayPeriod",hour<12?dates.am:dates.pm);
      if (dates.periodFirst) {
        parts.unshift(period,literal(dates.periodSpace));
        if (suffix) parts.push(literal(suffix.trimStart()));
      } else parts.push(literal(dates.periodSpace),period);
    } else if (suffix) parts.push(literal(suffix));
    if (f.timeZoneName) {
      if (parts.length) parts.push(literal(" "));
      parts.push(part("timeZoneName",ctx.write(zoneText(state,offset,abbr))));
    }
    return parts;
  }
  class DateTimeFormat extends Format {
    constructor(tags,options={},defaults="date") {
      super(tags);
      const state=states.get(this), {ctx,o}=state;
      const f=state.fields=fields(options,defaults,ctx.dates);
      state.zone=resolveZone(options.timeZone);
      o.timeZone=state.zone.name;
      o.numberingSystem=ctx.numberingSystem;
      const calendar=options.calendar ?? ctx.calendar;
      if (calendar!==undefined && !/^[a-z0-9]{3,8}(?:-[a-z0-9]{3,8})*$/i.test(calendar))
        throw new RangeError("Invalid calendar");
      o.calendar=calendar==="gregory" ? "gregory" : calendar==="buddhist" && ctx.dates.buddhistEra ?
        "buddhist" : ctx.dates.calendar || "gregory";
      if (f.hour) {
        const cycle=choice(options.hourCycle,["h11","h12","h23","h24"],ctx.dates.hour12?"h12":"h23");
        o.hourCycle=options.hour12===undefined ? cycle : options.hour12?"h12":"h23";
        o.hour12=o.hourCycle==="h11" || o.hourCycle==="h12";
      }
      if (options.timeStyle) o.timeStyle=options.timeStyle;
      if (options.dateStyle) o.dateStyle=options.dateStyle;
      if (!o.timeStyle && !o.dateStyle) Object.assign(o,f);
      this.format = value=>join(this.formatToParts(value));
    }
    formatToParts(value=Date.now()) {
      const ms=Number(value);
      if (!(Math.abs(ms)<=8640000000000000)) throw new RangeError("Invalid time value");
      const state=states.get(this);
      const [seconds,abbr]=state.zone.at(ms), offset=Math.trunc(seconds/60);
      const d=new Date(ms+offset*60000);
      const date=dateParts(state,d), time=timeParts(state,d,offset,abbr);
      if (date.length && time.length) date.push(literal(state.ctx.dates.dateTimeSep));
      return date.concat(time).filter(p=>p.value!=="");
    }
  }
  function dateString(defaults) {
    return function(tags,options) {
      const ms=Date.prototype.getTime.call(this);
      if (!Number.isFinite(ms)) return "Invalid Date";
      return new DateTimeFormat(tags,options,defaults).format(ms);
    };
  }
  return {DateTimeFormat,dateString};
}
