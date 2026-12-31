/* UPS print-only certification templates. Values are supplied by the authorized read-only RPC. */
(function(root){
'use strict';
const escape=v=>String(v??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
const term=t=>String(t||'').replace('TERM_','Term ');
const val=v=>v==null?'':escape(v);
const label=r=>r.subject+(r.group_name?' – '+r.group_name:'');
const fmtDate=d=>{try{return new Intl.DateTimeFormat('en-GB',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Dubai'}).format(new Date(d));}catch{return '—'}};
const header=(data,title,subtitle,logo,ref,page,total)=>'<header><img class="logo" src="'+escape(logo)+'" alt="UPS logo"><div><h1>UNIVERSAL PHILIPPINE SCHOOL</h1><div class="location">Al Ain, United Arab Emirates</div><h2>'+escape(title)+'</h2></div><div class="docref"><b>'+escape(ref)+'</b><br>'+escape(fmtDate(data.generated_at))+'<br>Page '+page+' / '+total+'</div></header><div class="meta"><b>Grade '+escape(data.grade)+' · '+escape(data.section)+'</b><span>SY '+escape(data.school_year)+'</span><span>'+escape(subtitle)+'</span></div>';
const sig=(role,name)=>'<div class="sig"><div class="space"></div><div class="line"></div><b>'+escape(name||'')+'</b><small>'+escape(role)+' · Signature over printed name</small><small>Date: __________________</small></div>';
const footer=(message,signers)=>'<div class="cert"><b>Certification:</b> '+escape(message)+'</div><div class="signatures">'+signers.join('')+'</div>';
const th=(v,cls='')=>'<th class="'+cls+'">'+escape(v)+'</th>';
const td=(v,cls='')=>'<td class="'+cls+'">'+val(v)+'</td>';
const names=(students)=>students.map(s=>({id:s.id,name:s.name,esis:s.esis}));
const grade=(s,t)=>s?.grades?.[t]??null;
// The general average includes each applicable subject once; component marks
// are not separate subjects when MAPE is assigned. Incomplete averages stay blank.
const normalizedSubject=r=>String(r.subject_code||r.subject||'').trim().toUpperCase().replace(/[\s_-]+/g,' ');
const mapeSubject=r=>/^(MAPE|MAPEH)(?:\b|$)/.test(normalizedSubject(r));
const mapeComponent=r=>/^(MUSIC|ARTS?|PE|P E|PHYSICAL EDUCATION)$/.test(normalizedSubject(r))||['MUSIC','ARTS','PE'].includes(String(r.subject_code||'').toUpperCase());
function averageGrade(subjects,maps,studentId,period){
 const assigned=subjects.map((r,i)=>({r,student:maps[i].get(studentId)})).filter(x=>x.student);
 const hasMape=assigned.some(x=>mapeSubject(x.r));
 const included=assigned.filter(x=>!(hasMape&&mapeComponent(x.r)));
 const grades=new Map();
 for(const {r,student} of included){
  const g=grade(student,period);
  if(g==null||g===''||!Number.isFinite(Number(g)))return null;
  const key=r.subject_id||normalizedSubject(r);
  const n=Number(g);
  if(grades.has(key)&&grades.get(key)!==n)return null;
  grades.set(key,n);
 }
 return grades.size?([...grades.values()].reduce((a,b)=>a+b,0)/grades.size).toFixed(2):null;
}
const rowStudent=(s,i)=>td(i+1,'num')+td(s.name,'student');
function build(type,data,logo){
 if(!data||!Array.isArray(data.records))throw Error('No authorized data returned');
 const portrait=type==='summary'||type==='checklist';const records=data.records,rec=records[0];
 const title={detail:'OFFICIAL SUBJECT CLASS RECORD',summary:'SUBJECT TERM GRADES SUMMARY',consolidated:'CONSOLIDATED CLASS GRADES VERIFICATION SHEET',checklist:'CLASS MARKS VERIFICATION MONITORING CHECKLIST'}[type];if(!title)throw Error('Unknown document');
 const ref='UPS-'+({detail:'CR',summary:'TS',consolidated:'CV',checklist:'MC'}[type])+'-'+String(data.reference||'SAMPLE');
 const pages=[];
 if(type==='detail'){
  if(!rec||!rec.approved||!rec.students?.length||!rec.assessments?.length)throw Error('An approved class record with saved assessments is required.');
  const assess=rec.assessments,rows=rec.students;
  {
   const body='<div class="sub"><b>Subject: '+escape(label(rec))+'</b><span>Teacher: '+escape(rec.teacher||'Not assigned')+'</span><span>Approved: '+escape(fmtDate(rec.approved_at))+'</span></div><p class="note">Raw marks / perfect scores.</p><table><thead><tr>'+th('#','num')+th('Student Name','student')+assess.map(a=>'<th>'+escape(a.label||a.code)+'<small>/ '+escape(a.max)+'</small></th>').join('')+th('Term Grade')+'</tr></thead><tbody>'+rows.map((s,i)=>'<tr>'+rowStudent(s,i)+assess.map(a=>td(s.scores?.[a.id])).join('')+td(grade(s,data.term),'grade')+'</tr>').join('')+'</tbody></table>'+footer('We certify that these marks have been checked against the original assessments and the approved class record.',[sig('Subject Teacher',rec.teacher),sig('Department Head',rec.head)]);
   pages.push(body);
  }
 }else if(type==='summary'){
  if(!rec||!rec.students?.length)throw Error('No eligible students in this subject.');
  const rows=rec.students;pages.push('<div class="sub"><b>Subject: '+escape(label(rec))+'</b><span>Teacher: '+escape(rec.teacher||'Not assigned')+'</span></div><p class="note">Only approved and finalized term grades appear. A blank indicates an unavailable approved grade.</p><table><thead><tr>'+th('#','num')+th('Student Name','student')+['Term 1','Term 2','Term 3'].map(x=>th(x)).join('')+'</tr></thead><tbody>'+rows.map((s,i)=>'<tr>'+rowStudent(s,i)+['TERM_1','TERM_2','TERM_3'].map(t=>td(grade(s,t),'grade')).join('')+'</tr>').join('')+'</tbody></table>'+footer('I confirm that the approved term grades shown agree with the official subject class records.',[sig('Subject Teacher',rec.teacher)]));
 }else if(type==='consolidated'){
  if(!records.length||!data.students?.length)throw Error('No eligible subjects or students.');
  const subjects=records,rows=data.students;
  {
   const maps=subjects.map(r=>new Map(r.students.map(s=>[s.id,s])));
   pages.push('<p class="note">Blank = grade not approved/finalized; dash = not enrolled. Average requires every applicable approved grade; MAPE counted once, its components excluded. Do not sign incomplete columns.</p><table class="consolidated"><thead><tr>'+th('#','num')+th('Student Name','student')+subjects.map(r=>th(label(r))).join('')+th('Average Grade','average')+'</tr></thead><tbody>'+rows.map((s,i)=>'<tr>'+rowStudent(s,i)+subjects.map((r,j)=>td(maps[j].has(s.id)?grade(maps[j].get(s.id),data.term):'—','grade')).join('')+td(averageGrade(subjects,maps,s.id,data.term),'grade average')+'</tr>').join('')+'</tbody><tfoot><tr><th colspan="2">Subject teacher</th>'+subjects.map(r=>td(r.teacher||'Unassigned','teacher')).join('')+td('—','average')+'</tr><tr><th colspan="2">Signature / Date</th>'+subjects.map(r=>'<td class="signcell">'+(r.approved?'<div class="line"></div><small>Date: ______</small>':'<small>Pending approval</small>')+'</td>').join('')+td('—','average')+'</tr></tfoot></table><div class="cert"><b>Certification:</b> Each subject teacher signing confirms that the student grades in their column agree with the approved subject class record. Do not sign columns with missing grades.</div>');
  }
 }else{
  if(!records.length)throw Error('No eligible subjects.');
  const rows=records;pages.push('<p class="note">Each subject teacher confirms the consolidated grades against the signed approved class record. Check only after verification is complete.</p><table class="checklist"><thead><tr>'+th('Subject / group')+th('Assigned teacher')+th('Approval')+th('Verified')+th('Date')+th('Signature')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+td(label(r),'subject')+td(r.teacher||'Unassigned','teacher')+td(r.approved?'Approved':'Pending','approval')+'<td><span class="checkbox"></span></td><td class="write"></td><td class="write"></td></tr>').join('')+'</tbody></table>'+footer('We confirm that all required subject records have been verified before marks release. Incomplete or unsigned entries must be resolved.',[sig('Class Adviser',data.adviser),sig('Academic Supervisor','')]));
 }
 const subtitle=type==='summary'?'Terms 1–3':term(data.term);
 const rowCount=type==='checklist'?records.length:type==='consolidated'?data.students.length:rec.students.length;
 const colCount=type==='consolidated'?records.length+1:type==='detail'?rec.assessments.length+1:3;
 const font=portrait?(rowCount>32?7.5:8.5):(rowCount>28||colCount>12?6.5:7.5);
 const padding=portrait?(rowCount>32?.6:.9):(rowCount>28?.35:.65);
 const width=portrait?197:284,height=portrait?284:197;
 return '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>'+escape(title)+'</title><style>@page{size:A4 '+(portrait?'portrait':'landscape')+';margin:6mm}*{box-sizing:border-box}html,body{margin:0;padding:0;background:white;color:#23202b;font-family:Helvetica,Arial,sans-serif;font-size:9pt;line-height:1.12;print-color-adjust:exact;-webkit-print-color-adjust:exact}section.sheet{position:relative;width:'+width+'mm;height:'+height+'mm;margin:0 auto;overflow:hidden;break-inside:avoid;page-break-inside:avoid}.sheet-content{position:absolute;top:0;left:0;width:100%;transform-origin:top left}header{display:grid;grid-template-columns:12mm 1fr 38mm;align-items:center;gap:2mm;border-bottom:1.5pt solid #592882;padding:0 0 1.4mm;margin-bottom:1.4mm}.logo{width:12mm;height:12mm;object-fit:contain}.location{color:#6a5a77;font-size:7.5pt}h1{font-size:11pt;line-height:1.1;color:#3d1b61;margin:0 0 .5mm;font-weight:700}h2{font-size:10pt;color:#592882;margin:1mm 0 0;line-height:1.12}.docref{text-align:right;font-size:6.5pt;color:#64586f;overflow-wrap:anywhere}.meta{display:flex;justify-content:space-between;flex-wrap:wrap;gap:1mm;background:#eee7f7;border:1px solid #cbb8df;padding:1.1mm 2mm;border-radius:.8mm;color:#3d1b61;margin-bottom:1.4mm}.sub{display:flex;flex-wrap:wrap;justify-content:space-between;gap:1mm;font-size:8pt;margin:1mm 0}.note{font-size:7pt;color:#65576f;margin:1mm 0 1.5mm}table{width:100%;border-collapse:collapse;table-layout:fixed}th,td{border:.5pt solid #bdb2cb;padding:'+padding+'mm .65mm;text-align:center;vertical-align:middle;font-size:'+font+'pt;overflow-wrap:anywhere}th{background:#e9dff4;color:#3d1b61;font-weight:700}th small{display:block;font-size:.85em;color:#64586f;margin-top:.2mm}.student{text-align:left;width:'+(portrait?'45%':colCount>15?'22%':'25%')+'}.num{width:5mm}.grade{font-weight:700}.teacher{white-space:normal}.signcell{height:10mm;vertical-align:bottom}.signcell small{font-size:.85em}.cert{font-size:7pt;padding:1.4mm 2mm;background:#f5f0fa;border-left:1.5pt solid #7847a2;margin-top:2mm}.signatures{display:flex;gap:10mm;justify-content:center;margin:1mm 0 0}.sig{flex:1;max-width:75mm;text-align:center;min-width:0}.sig .space{height:7mm}.line{border-bottom:.6pt solid #5f546a}.sig b{display:block;margin:.6mm 0;font-size:8pt;min-height:2mm}.sig small{display:block;font-size:7pt}.checklist th:nth-child(1){width:25%}.checklist th:nth-child(2){width:22%}.checklist th:nth-child(3){width:12%}.checklist th:nth-child(4){width:9%}.checklist th:nth-child(5){width:12%}.checklist td{height:'+(rowCount>24?6:9)+'mm}.checklist .subject,.checklist .teacher{text-align:left}.checkbox{display:inline-block;border:1px solid #6d6078;width:3mm;height:3mm}.consolidated .student{width:'+(colCount>12?'22%':'25%')+'}.consolidated .teacher{font-size:.92em}.consolidated .average{background:#eee3f7;font-weight:700;color:#3d1b61}tr{break-inside:avoid}thead{display:table-header-group}tfoot{display:table-row-group}@media screen{section.sheet{margin:6mm auto;border:1px solid #ddd}}@media print{section.sheet{margin:0;border:0}}</style></head><body>'+pages.map((body,i)=>'<section class="sheet"><div class="sheet-content">'+header(data,title,subtitle,logo,ref,i+1,pages.length)+body+'</div></section>').join('')+'</body></html>';
}
// Measure the entire document after fonts and logo load. Only shrink when
// required, expanding its unscaled width so the printed table uses the page.
function fit(doc){
 const sheet=doc.querySelector('.sheet'),content=doc.querySelector('.sheet-content');
 if(!sheet||!content)throw Error('Missing one-page print layout.');
 const w=sheet.clientWidth-2,h=sheet.clientHeight-2;
 if(w<=0||h<=0)throw Error('Print layout is not measurable.');
 let scale=1;
 content.style.transform='none';
 for(let i=0;i<16;i++){
  content.style.width=(w/scale)+'px';
  const bounds=content.getBoundingClientRect();
  const naturalH=Math.max(bounds.height,content.scrollHeight),naturalW=Math.max(bounds.width,content.scrollWidth);
  const factor=Math.min(1,h/(naturalH*scale),w/(naturalW*scale));
  if(factor>=1){content.style.transform='scale('+scale+')';return scale;}
  scale*=factor*.985;
 }
 throw Error('Could not fit the complete document to A4. Please try again.');
}
root.UPSCertPrint={build,fit};
if(typeof module==='object'&&module.exports)module.exports={build,fit};
})(typeof globalThis!=='undefined'?globalThis:window);
