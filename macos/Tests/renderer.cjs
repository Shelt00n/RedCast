// Run with node Tests/renderer.cjs. No remote scripts or third-party test packages.
const fs=require("node:fs"), vm=require("node:vm"), path=require("node:path");
const assert=require("node:assert/strict");
const read=f=>fs.readFileSync(path.join(__dirname,"../Resources/Math",f),"utf8");
const temml={};
vm.runInNewContext(read("temml.min.js"),temml);
let count=0, tags=[], out=[];
const make=tag=>{
  tags.push(tag);
  return {append(){},setAttribute(){},style:{},classList:{add(){throw Error("Math render failed")}},
    replaceChildren(){},getBoundingClientRect(){return {height:90}}};
};
const context={
  document:{querySelector:()=>make("main"),createElement:make,createElementNS:(_,tag)=>make(tag)},
  ResizeObserver:class {observe(){}},
  window:{webkit:{messageHandlers:{height:{postMessage(){count++}}}}},
  temml:{render:(text,_,opts)=>out.push(temml.temml.renderToString(text,opts))}
};
vm.runInNewContext(read("answer.js"),context);
const block=String.fromCharCode(96).repeat(3);
context.updateAnswer(String.raw`Ответ **\(x^2\)**, $a_1$.
\[\frac{-b \pm \sqrt{b^2-4ac}}{2a}\]
$$\int_{0}^{\pi} \sin x\,dx = 2$$
\[\begin{pmatrix}1&2\\3&4\end{pmatrix}\]`,15);
assert.equal(out.length,5);
assert.ok(out[2].includes("mfrac")&&out[2].includes("msqrt"));
assert.ok(out[4].includes("mtable"));
context.updateAnswer(block+'plot\n{"title":"<script>", "series":[{"name":"line","points":[[0,0],[1,2]]}]}\n'+block,15);
assert.ok(tags.includes("polyline")&&!tags.includes("script"));
context.updateAnswer(block+"plot\n{}\n"+block,15);
assert.equal(tags.at(-1),"pre");
context.updateAnswer(block+"js\nconst dollar = '$a$'\n"+block,15);
assert.equal(out.length,5);
context.updateAnswer("|a|b|\n|---|---|\n|1|2|",15);
assert.ok(tags.includes("table"));
assert.equal(count,5);
console.log("OK · math delimiters, fraction, root, integral, matrix, plot, invalid series, code, table");
