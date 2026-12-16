(()=>{"use strict";
const regs={ax:0,cx:1,dx:2,bx:3,sp:4,bp:5,si:6,di:7},bytes={al:0,cl:1,dl:2,bl:3,ah:4,ch:5,dh:6,bh:7};
function num(s){s=s.trim().toLowerCase();if(/^[-+]?0x[\da-f]+$/.test(s))return Number(s);if(/^[-+]?\d+$/.test(s))return Number(s);if(/^[-+]?\$[\da-f]+$/.test(s))return Number(s.replace("$","0x"));throw Error("Expected numeric literal, got "+s)}
function split(s){return s.split(/,(?![^"]*")/).map(x=>x.trim())}
function unquote(s){return s.slice(1,-1).replace(/\\n/g,"\n").replace(/\\"/g,'"')}
function dataSize(a,w){return split(a).reduce((t,v)=>t+(v.startsWith('"')?unquote(v).length:w),0)}
function assemble(src,format){
 const lines=src.split(/\r?\n/),items=[],labels={};let pc=0x7c00;
 const clean=s=>s.replace(/;.*$/,"").trim();
 function sizeOf(s){const p=s.match(/^(\S+)(?:\s+(.*))?$/),op=p[1].toLowerCase(),a=p[2]||"";if(op==="db")return dataSize(a,1);if(op==="dw")return dataSize(a,2);if(["nop","hlt","cli","sti","lodsb"].includes(op))return 1;if(["int","jmp","jz","je"].includes(op))return 2;if(op==="test"||op==="xor")return 2;if(op==="mov"){const[d]=split(a);if(regs[d]!=null)return 3;if(bytes[d]!=null)return 2}throw Error("Unsupported instruction: "+s)}
 for(let n=0;n<lines.length;n++){let s=clean(lines[n]);if(!s)continue;let m=s.match(/^([\w.$]+):$/);if(m){labels[m[1]]=pc;continue}if(/^bits\s+16$/i.test(s))continue;m=s.match(/^org\s+(.+)$/i);if(m){pc=num(m[1]);continue}items.push({line:n+1,s,at:pc});pc+=sizeOf(s)}
 const resolve=s=>labels[s]??num(s),out=[],emit=v=>out.push(v&255),word=v=>{emit(v);emit(v>>8)};
 for(const it of items){const p=it.s.match(/^(\S+)(?:\s+(.*))?$/),op=p[1].toLowerCase(),arg=p[2]||"";
 if(op==="db"||op==="dw"){for(const v of split(arg)){if(v.startsWith('"'))for(const c of unquote(v))emit(c.charCodeAt(0));else if(op==="dw")word(resolve(v));else emit(resolve(v))}continue}
 if(op==="nop"){emit(0x90);continue}if(op==="hlt"){emit(0xf4);continue}if(op==="cli"){emit(0xfa);continue}if(op==="sti"){emit(0xfb);continue}if(op==="lodsb"){emit(0xac);continue}
 if(op==="int"){emit(0xcd);emit(num(arg));continue}
 if(op==="jmp"||op==="jz"||op==="je"){const rel=resolve(arg)-(it.at+2);if(rel< -128||rel>127)throw Error("Line "+it.line+": short branch target out of range");emit(op==="jmp"?0xeb:0x74);emit(rel);continue}
 if(op==="mov"){const[d,v]=split(arg);if(regs[d]!=null){emit(0xb8+regs[d]);word(resolve(v))}else if(bytes[d]!=null){emit(0xb0+bytes[d]);emit(resolve(v))}else throw Error("Line "+it.line+": unsupported MOV target");continue}
 if(op==="xor"){const[d,v]=split(arg);if(regs[d]==null||regs[v]==null)throw Error("Line "+it.line+": XOR supports 16-bit registers only");emit(0x31);emit(0xc0|(regs[v]<<3)|regs[d]);continue}
 if(op==="test"){const[d,v]=split(arg);if(d!=="al"||v!=="al")throw Error("Line "+it.line+": only TEST AL,AL is supported");emit(0x84);emit(0xc0);continue}
 throw Error("Line "+it.line+": unsupported "+op)}
 if(out.length>510)throw Error("Boot code exceeds 510 bytes; reduce source size");
 if(format==="bin")return{blob:new Blob([new Uint8Array(out)],{type:"application/octet-stream"}),bytes:out.length,note:"Raw flat binary; not directly bootable."};
 const boot=new Uint8Array(512);boot.set(out);boot[510]=0x55;boot[511]=0xaa;
 if(format==="img"){const img=new Uint8Array(1474560);img.set(boot);return{blob:new Blob([img]),bytes:out.length,note:"1.44 MB floppy image with BIOS boot signature."}}
 if(format==="iso")return{blob:new Blob([makeIso(boot)]),bytes:out.length,note:"ISO9660 image with El Torito no-emulation boot catalog."};
 throw Error("Unknown output format");
}
function makeIso(boot){
 const S=2048,N=22,b=new Uint8Array(S*N);
 const le16=(o,v)=>{b[o]=v&255;b[o+1]=(v>>>8)&255},be16=(o,v)=>{b[o]=(v>>>8)&255;b[o+1]=v&255};
 const both16=(o,v)=>{le16(o,v);be16(o+2,v)},both32=(o,v)=>{for(let i=0;i<4;i++)b[o+i]=(v>>>(8*i))&255;for(let i=0;i<4;i++)b[o+4+i]=(v>>>(24-8*i))&255};
 const ascii=(o,s,n)=>{for(let i=0;i<n;i++)b[o+i]=i<s.length?s.charCodeAt(i):32};
 const date=(o)=>{b[o]=126;b[o+1]=12;b[o+2]=16;b[o+3]=0;b[o+4]=0;b[o+5]=0;b[o+6]=0};
 // Primary Volume Descriptor.
 let o=16*S;b[o]=1;ascii(o+1,"CD001",5);b[o+6]=1;ascii(o+8,"WEBVIEW VM LAB",32);ascii(o+40,"WEBVIEW_VM_LAB",32);ascii(o+190,"WEBVIEW",128);ascii(o+318,"WEBVIEW",128);both32(o+80,N);both16(o+120,1);both16(o+124,1);both16(o+128,S);both32(o+132,1);
 // Root directory record: directory extent 21, one sector.
 const r=o+156;b[r]=34;b[r+1]=0;b[r+2]=21;b[r+6]=0;b[r+10]=0;b[r+18]=126;b[r+19]=12;b[r+20]=16;b[r+25]=2;both16(r+28,1);b[r+32]=1;b[r+33]=0;
 // Volume descriptor terminator.
 o=17*S;b[o]=255;ascii(o+1,"CD001",5);b[o+6]=1;
 // El Torito boot record points to boot catalog at sector 19.
 o=18*S;b[o]=0;ascii(o+1,"CD001",5);b[o+6]=1;ascii(o+7,"EL TORITO SPECIFICATION",23);b[o+71]=19;
 // Validation entry and boot entry.
 o=19*S;b[o]=1;b[o+1]=0;ascii(o+4,"WEBVIEW VM",24);let sum=0;for(let i=0;i<32;i+=2)sum+=b[o+i]|(b[o+i+1]<<8);le16(o+28,(-sum)&65535);b[o+30]=0x55;b[o+31]=0xaa;
 b[o+32]=0x88;b[o+33]=0;b[o+34]=0;b[o+35]=0;b[o+36]=1;b[o+37]=0;le16(o+38,1);b[o+40]=20;
 // Boot image at sector 20.
 b.set(boot,20*S);
 // Root directory sector 21: '.' and '..' records.
 o=21*S;function dirrec(pos,extent,name){const len=33+name.length+(name.length%2===0?1:0);b[pos]=len;b[pos+1]=0;both32(pos+2,extent);both32(pos+10,S);date(pos+18);b[pos+25]=2;both16(pos+28,1);b[pos+32]=name.length;for(let i=0;i<name.length;i++)b[pos+33+i]=name[i];return pos+len}
 dirrec(o,21,[0]);dirrec(o+34,21,[1]);
 return b;
}
window.MiniX86={assemble};
})();