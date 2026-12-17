"use strict";
const root = document.querySelector("main");
function add(parent, tag, text, cls) {
  const e=document.createElement(tag);
  if (text!=null) e.textContent=text;
  if (cls) e.className=cls;
  parent.append(e);
  return e;
}
function formula(parent, src, display) {
  const el=add(parent,display?"div":"span",null,display?"display":"inline");
  try {
    if (src.length>6500) throw Error();
    temml.render(src.trim(),el,{displayMode:display,trust:false,throwOnError:true,
      maxExpand:400,maxSize:[50,10],strict:false});
  } catch { el.textContent=src.trim();el.classList.add("bad"); }
}
function inline(parent,text) {
  const re=/\x60([^\x60]+)\x60|\\\((.+?)\\\)|(?<![\\\w$])\$(?=[^\s$])([^\n$]*?[^\s\\$])\$(?!\d)|\*\*([^*]+)\*\*|__([^_]+)__/g;
  let at=0;
  for (const m of text.matchAll(re)) {
    parent.append(text.slice(at,m.index));
    if(m[1]) add(parent,"code",m[1]);
    else if(m[2]||m[3]) formula(parent,m[2]||m[3],false);
    else inline(add(parent,"strong"),m[4]||m[5]);
    at=m.index+m[0].length;
  }
  parent.append(text.slice(at));
}
function chart(parent,s) {
  const spec=JSON.parse(s);
  if(!Array.isArray(spec.series)||!spec.series.length||spec.series.length>6) throw Error();
  const sets=spec.series, pts=sets.flatMap(l=>l.points);
  if(pts.length>1500||!sets.every(l=>Array.isArray(l.points)&&l.points.length)
      ||!pts.every(p=>Array.isArray(p)&&p.length===2&&p.every(n=>Number.isFinite(n)&&Math.abs(n)<1e100))) throw Error();
  const range=i=>{
    const v=pts.map(p=>p[i]),a=Math.min(...v),b=Math.max(...v);
    const d=(b-a||Math.abs(a)||1)*(a===b?.5:.06);
    if(!(a-d<b+d)) throw Error();
    return [a-d,b+d];
  };
  const [x0,x1]=range(0),[y0,y1]=range(1);
  const fig=add(parent,"figure");
  add(fig,"figcaption",String(spec.title||"График").slice(0,90));
  function svg(parent,type,attrs,text) {
    const element=document.createElementNS("http://www.w3.org/2000/svg",type);
    for(const [k,v] of Object.entries(attrs)) element.setAttribute(k,v);
    if(text!=null) element.textContent=text;
    parent.append(element);
    return element;
  }
  const plot=svg(fig,"svg",{viewBox:"0 0 440 255",role:"img","aria-label":spec.title||"График"});
  const X=x=>66+350*(x-x0)/(x1-x0),Y=y=>207-180*(y-y0)/(y1-y0);
  function line(a,b,c,d,color="#364154"){svg(plot,"line",{x1:a,y1:b,x2:c,y2:d,stroke:color})}
  const fmt=n=>String(Number(n.toPrecision(3)));
  for(let i=0;i<=4;i++){
    const x=x0+i*(x1-x0)/4,y=y0+i*(y1-y0)/4;
    line(X(x),27,X(x),207);line(66,Y(y),416,Y(y));
    svg(plot,"text",{x:X(x),y:225,"text-anchor":"middle"},fmt(x));
    svg(plot,"text",{x:60,y:Y(y)+4,"text-anchor":"end"},fmt(y));
  }
  if(x0<=0&&x1>=0)line(X(0),27,X(0),207,"#8895ab");
  if(y0<=0&&y1>=0)line(66,Y(0),416,Y(0),"#8895ab");
  svg(plot,"text",{x:66,y:16},String(spec.y||"y").slice(0,42));
  svg(plot,"text",{x:240,y:247,"text-anchor":"middle"},String(spec.x||"x").slice(0,42));
  const key=add(fig,"div",null,"legend");
  sets.forEach((l,i)=>{
    const stroke=["#83c4ff","#ff8d87","#6bdcb5","#e6be70","#c3a6ff","#73e2ef"][i];
    svg(plot,"polyline",{points:l.points.map(([x,y])=>X(x)+","+Y(y)).join(" "),fill:"none",stroke,"stroke-width":2.4,"stroke-linejoin":"round"});
    if(l.points.length<=30) for(const [x,y] of l.points) {
      const dot=svg(plot,"circle",{cx:X(x),cy:Y(y),r:3,fill:stroke});
      svg(dot,"title",{},x+", "+y);
    }
    add(key,"span",String(l.name||i+1)).style.color=stroke;
  });
}
function prose(str) {
  const lines=str.trim().split("\n");
  for(let i=0;i<lines.length;i++){
    let t=lines[i].trim();if(!t)continue;
    if(t.includes("|")&&/^\|?\s*:?-{2,}.*\|/.test(lines[i+1]||"")){
      const table=add(add(root,"div",null,"table"),"table");
      const row=(raw,tag)=>{const tr=add(table,"tr"); for(const c of raw.trim().replace(/^\||\|$/g,"").split("|")) inline(add(tr,tag),c.trim())};
      row(t,"th");i++;
      while(i+1<lines.length&&lines[i+1].includes("|")) row(lines[++i],"td");
    } else if(/^#{1,6} /.test(t)) inline(add(root,"h3"),t.replace(/^#+ /,""));
    else inline(add(root,"p"),t.replace(/^[-*] /,"•  "));
  }
}
function updateAnswer(source,size) {
  root.style.fontSize=size+"px";
  root.replaceChildren();
  const re=/\x60{3}([^\n]*)\n([\s\S]*?)(?:\x60{3}|$)|\$\$([\s\S]*?)\$\$|\\\[([\s\S]*?)\\\]|\\begin\{(equation\*?|align\*?|gather\*?)\}([\s\S]*?)\\end\{\5\}/g;
  let end=0;
  for(const m of source.matchAll(re)){
    prose(source.slice(end,m.index));end=m.index+m[0].length;
    if(m[2]!==undefined) {
      const lang=m[1].trim().toLowerCase(), raw=m[2].trimEnd();
      if(lang==="plot"){try{chart(root,raw)}catch{add(root,"pre",raw)}}
      else if(["math","latex","tex"].includes(lang))formula(root,raw.replace(/^\$\$|\$\$$/g,""),true);
      else add(root,"pre",raw);
    } else formula(root,m[5]?m[0]:m[3]??m[4],true);
  }
  prose(source.slice(end));
  measure();
}
function measure(){window.webkit.messageHandlers.height.postMessage(Math.ceil(root.getBoundingClientRect().height)+2)}
new ResizeObserver(measure).observe(root);
