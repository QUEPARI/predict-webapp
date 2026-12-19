export function bindAdminScoreAlert(button,client,{isCurrent,onOpen}){
 let conflictTimer,checking=false,timer,busy=false,stopped=false;
 const home=button.closest('header')?.querySelector('.header-home');
 const group=document.createElement('div'), flag=document.createElement('button');
 group.style.cssText='display:flex;align-items:center;justify-self:start';
 if(home){home.before(group);group.append(home,flag);}
 flag.type='button';flag.hidden=true;flag.className='header-icon';flag.innerHTML='<span class="header-disc" style="border-color:#dc3545;color:white;background:#b42334;font-size:21px;font-weight:bold">!</span>';
 let rows=[],dlg;
 const add=(parent,tag,value)=>{const el=document.createElement(tag);el.textContent=value;parent.append(el);return el};
 const date=value=>new Date(value).toLocaleString('nl-NL',{dateStyle:'short',timeStyle:'short',timeZone:'Europe/Amsterdam'});
 function updateFlag(){flag.hidden=!rows.length;flag.title=rows.length+' afwijkende uitslagen controleren';flag.setAttribute('aria-label',flag.title);}
 flag.onclick=()=>{
  if(dlg?.open||!isCurrent())return;
  dlg=document.createElement('dialog');dlg.setAttribute('aria-label','Afwijkende uitslagen');dlg.style.cssText='box-sizing:border-box;width:min(92vw,30rem);height:fit-content;max-height:85dvh;overflow:auto;padding:1rem;color:var(--txt);background:var(--panel);border-radius:1rem';
  document.body.append(dlg);const dialog=dlg;dlg.onclose=()=>{dialog.remove();if(dlg===dialog)dlg=null;};
  add(dlg,'h2','Afwijkende uitslagen');
  for(const row of rows){const section=add(dlg,'section','');section.style.cssText='border-top:1px solid #8886;padding:.6rem 0';
   add(section,'small',row.tournament);add(section,'h3',row.home+' – '+row.away);
   add(section,'p','Handmatig: '+row.manual.join('–')+' · '+(row.actor||'Onbekend')+' · '+date(row.at));
   add(section,'p','Mastercaller: '+row.source.join('–')+' · gecontroleerd '+date(row.checked));
   const actions=add(section,'div','');actions.style.cssText='display:flex;flex-wrap:wrap;gap:.5rem';
   const status=add(section,'span','');status.setAttribute('role','status');
   for(const keep of [true,false]){const btn=add(actions,'button',keep?'Behoud handmatige score':'Update score');btn.type='button';btn.onclick=async()=>{
    if(!isCurrent())return;
    actions.querySelectorAll('button').forEach(b=>b.disabled=true);
    try{const res=await client.rpc('admin_resolve_score_conflict',{p_match:row.id,p_manual:row.manual,p_source:row.source,p_at:row.at,p_keep:keep});if(res.error)throw res.error;
     rows=rows.filter(v=>v.id!==row.id);updateFlag();section.remove();if(!dialog.querySelector('section')&&dialog.open)dialog.close();
     document.dispatchEvent(new Event('predict-results-changed'));
    }catch(err){status.textContent=err.message||'Opslaan mislukt.';actions.querySelectorAll('button').forEach(b=>b.disabled=false);}
   };}
  }
  add(dlg,'button','Sluiten').onclick=()=>dialog.close();dlg.showModal();
 };
 async function refreshConflicts(){
  if(stopped||checking||!button.isConnected||!isCurrent())return;
  checking=true;clearTimeout(conflictTimer);
  try{
   const result=await client.rpc('admin_score_conflicts');
   if(stopped||!button.isConnected||!isCurrent())return;
   if(!result.error&&Array.isArray(result.data)){rows=result.data;updateFlag();}
  }catch{ /* Keep the last known alerts until the next refresh. */ }finally{checking=false;if(!stopped)conflictTimer=setTimeout(refreshConflicts,60000);}
 }
 async function refresh(){
  if(stopped||!button.isConnected||!isCurrent())return;
  if(busy)return;busy=true;clearTimeout(timer);
  try{const r=await client.rpc('admin_result_alert');if(stopped||!button.isConnected||!isCurrent())return;if(r.error)throw r.error;
   const count=Number(r.data?.count)||0;button.hidden=count===0;button.querySelector('[data-score-count]').textContent=String(count);button.setAttribute('aria-label',`${count} gestarte wedstrijden zonder eindstand`);button.title=`${count} uitslagen invullen`;
   const blocked=r.data?.blocked_archives||[];document.querySelectorAll('[data-blocked-archives]').forEach(host=>{host.innerHTML='';if(blocked.length){const p=document.createElement('p');p.className='notice';p.textContent='Archivering wacht op ontbrekende uitslagen: '+blocked.map(t=>t.name).join(', ');host.append(p);}});
   const next=Date.parse(r.data?.next_start)-Date.parse(r.data?.server_now);timer=setTimeout(refresh,Number.isFinite(next)&&next>0?Math.max(1000,Math.min(next+100,60000)):60000);
  }catch{if(!stopped)timer=setTimeout(refresh,60000);}finally{busy=false;}
 }
 button.onclick=onOpen;const changed=()=>{refreshConflicts();refresh();};const visible=()=>{if(!document.hidden)changed();};document.addEventListener('visibilitychange',visible);document.addEventListener('predict-results-changed',changed);changed();
 return ()=>{stopped=true;clearTimeout(conflictTimer);if(dlg?.open)dlg.close();if(home&&group.parentNode){group.before(home);group.remove();}clearTimeout(timer);document.removeEventListener('visibilitychange',visible);document.removeEventListener('predict-results-changed',changed);};
}
