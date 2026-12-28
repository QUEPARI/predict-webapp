const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export function mountRoundPoints(host,ctx,tournament,{getBusy=()=>false,setBusy=()=>{}}={}){
 let expected=structuredClone(tournament.rules||[]),busy=false;
 const alive=()=>host.isConnected&&ctx.isCurrent()&&!ctx.signal?.aborted;
 host.innerHTML=`<summary>Puntenberekening</summary><fieldset class="stack" data-variants disabled><legend>Puntentellingen</legend><label>Variant <select data-slot></select></label><label>Naam <input data-name maxlength="48" placeholder="Bijv. Dubbele finalepunten"></label><div class="toolbar"><button type="button" class="btn secondary" data-load>Laden</button> <button type="button" class="btn secondary" data-store>Variant bewaren</button> <button type="button" class="ghost" data-remove>Verwijderen</button></div><small>Bewaar maximaal vijf varianten voor dit toernooi. Laden vult de rondepunten in. Pas met ‘Opslaan + herberekenen’ verandert het klassement.</small></fieldset><form class="stack round-points-form" novalidate><p class="hint">Pas de punten per ronde aan. Opslaan herberekent bestaande voorspellingen, het toernooiklassement en alle pouleklassementen.</p>${expected.length?`<div class="table-wrap"><table class="round-points-table"><thead><tr><th scope="col">Ronde</th><th scope="col">Juiste winnaar</th><th scope="col">Exacte score</th></tr></thead><tbody>${expected.map(r=>`<tr data-points-round="${esc(r.id)}"><th scope="row">${esc(r.name)}</th><td><input aria-label="${esc(r.name)}: punten juiste winnaar" data-winner type="number" inputmode="numeric" min="0" max="1000" step="1" required value="${esc(r.winner_points)}"></td><td><input aria-label="${esc(r.name)}: punten exacte score" data-exact type="number" inputmode="numeric" min="0" max="1000" step="1" required value="${esc(r.exact_points)}"></td></tr>`).join('')}</tbody></table></div>`:'<p class="hint">Dit toernooi heeft nog geen rondes.</p>'}<p data-points-message role="status" aria-live="polite"></p><button type="submit" class="btn" ${expected.length?'':'disabled'}>Opslaan + herberekenen</button></form>`;
 // Fetch all matches once when opened, including finished and future rounds.
 let formatsRequested=false;
 async function showFormats(){
  if(!host.open||!expected.length||formatsRequested||!alive())return;
  formatsRequested=true;
  try{
   const {data,error}=await ctx.supabase.rpc('admin_match_overview',{p_tournament:tournament.id,p_pending:false});
   if(error)throw error;
   if(!alive())return;
   const formats=new Map();
   for(const m of data||[]){
    if(m.home_name==='Vrijgesteld'||m.away_name==='Vrijgesteld'||!['legs','sets'].includes(m.score_unit)||!Number.isInteger(m.first_to)||m.first_to<1)continue;
    if(!formats.has(m.round_id))formats.set(m.round_id,new Set());
    formats.get(m.round_id).add(m.first_to);
   }
   for(const row of host.querySelectorAll('[data-points-round]')){
    const values=formats.get(row.dataset.pointsRound);
    if(!values?.size)continue;
    const label=document.createElement('small');
    label.style.fontWeight='normal';
    label.textContent=' · first to '+[...values].sort((a,b)=>a-b).join(' / ');
    row.querySelector('th').append(label);
   }
  }catch{formatsRequested=false;}
 }
 host.addEventListener('toggle',showFormats,{signal:ctx.signal});
 showFormats();
 const form=host.querySelector('form'),message=host.querySelector('[data-points-message]'),detail=host.closest('[data-detail]');

 const box=host.querySelector('[data-variants]'),slot=box.querySelector('[data-slot]'),name=box.querySelector('[data-name]');
 let variants=[],ready=false,loading=false;
 const selected=()=>variants.find(v=>v.slot===Number(slot.value));
 function buttons(){const v=selected();name.value=v?.name||'';box.querySelector('[data-load]').disabled=!v;box.querySelector('[data-remove]').disabled=!v;box.querySelector('[data-store]').textContent=v?'Variant bijwerken':'Variant bewaren';}
 function drawVariants(pos){slot.replaceChildren(...Array.from({length:5},(_,i)=>new Option((i+1)+' · '+(variants.find(v=>v.slot===i+1)?.name||'Leeg'),String(i+1))));slot.value=String(pos);buttons();}
 function notify(msg,error=false){message.className=error?'error':'hint';message.textContent=msg;}
 async function variantsRpc(args){const r=await ctx.supabase.rpc('admin_round_points_variants',{p_tournament:tournament.id,...args});if(r.error)throw r.error;return r.data;}
 async function initVariants(){if(!host.open||ready||loading||!expected.length)return;loading=true;try{variants=await variantsRpc({});if(alive()){drawVariants(variants[0]?.slot||1);box.disabled=false;ready=true;}}catch(e){if(alive())notify('Varianten laden mislukt: '+e.message,true);}finally{loading=false;}}
 host.addEventListener('toggle',initVariants,{signal:ctx.signal});initVariants();
 slot.onchange=buttons;box.oninput=e=>e.stopPropagation();
 const rows=()=>[...form.querySelectorAll('[data-points-round]')];
 box.querySelector('[data-load]').onclick=()=>{const v=selected();if(!v||busy||getBusy())return;const byId=new Map(v.rules.map(r=>[r.id,r]));if(byId.size!==rows().length||rows().some(r=>!byId.has(r.dataset.pointsRound))){notify('De rondes zijn gewijzigd. Werk deze variant eerst bij.',true);return;}for(const row of rows()){const r=byId.get(row.dataset.pointsRound);row.querySelector('[data-winner]').value=r.winner_points;row.querySelector('[data-exact]').value=r.exact_points;}if(detail)detail.dataset.koDirty='true';notify(v.name+' geladen. Klik op Opslaan + herberekenen om deze telling toe te passen.');};
 async function changeVariant(action){if(busy||getBusy()||!alive())return;const pos=Number(slot.value),v=selected();const args={p_slot:pos,p_action:action,p_revision:v?.revision||null};
 if(action==='save'){if(!name.value.trim()){notify('Geef deze variant een naam.',true);name.focus();return;}if(!form.reportValidity())return;args.p_name=name.value.trim();args.p_rules=rows().map(row=>({id:row.dataset.pointsRound,winner_points:Number(row.querySelector('[data-winner]').value),exact_points:Number(row.querySelector('[data-exact]').value)}));}
 if(action==='delete'&&(!v||!confirm('Variant “'+v.name+'” verwijderen? De actieve punten blijven gelijk.')))return;
 busy=true;setBusy(true);box.disabled=true;try{variants=await variantsRpc(args);if(alive()){drawVariants(pos);notify(action==='delete'?'Variant verwijderd.':'Variant bewaard. De actieve punten zijn ongewijzigd.');}}catch(e){if(alive())notify(e.message,true);}finally{busy=false;setBusy(false);if(alive())box.disabled=false;}}
 box.querySelector('[data-store]').onclick=()=>changeVariant('save');box.querySelector('[data-remove]').onclick=()=>changeVariant('delete');
 let otherDirty=detail?.dataset.koDirty==='true';
 detail?.addEventListener('input',e=>{if(alive()&&!host.contains(e.target))otherDirty=true;},{signal:ctx.signal});
 form.onsubmit=async e=>{
  e.preventDefault();if(busy||getBusy()||!expected.length||!alive())return;
  const fields=[...form.querySelectorAll('input')];
  const invalid=fields.filter(i=>i.value.trim()===''||!Number.isInteger(Number(i.value))||Number(i.value)<0||Number(i.value)>1000);
  fields.forEach(i=>i.setAttribute('aria-invalid',String(invalid.includes(i))));
  if(invalid.length){message.className='error';message.textContent='Vul per ronde hele punten tussen 0 en 1000 in.';invalid[0].focus();return;}
  const rules=[...form.querySelectorAll('[data-points-round]')].map(row=>({id:row.dataset.pointsRound,winner_points:Number(row.querySelector('[data-winner]').value),exact_points:Number(row.querySelector('[data-exact]').value)}));
  busy=true;setBusy(true);message.className='hint';message.textContent='Punten opslaan en herberekenen…';
  const controls=[...(detail?.parentElement||host).querySelectorAll('input,select,textarea,button')],states=controls.map(x=>x.disabled);controls.forEach(x=>x.disabled=true);
  try{
   const {data,error}=await ctx.supabase.rpc('admin_save_round_scoring',{p_tournament:tournament.id,p_rules:rules,p_expected:expected});if(error)throw error;
   if(!alive())return;
   expected=structuredClone(data.rules);tournament.rules=structuredClone(data.rules);
   fields.forEach(i=>i.defaultValue=i.value);
   if(detail)detail.dataset.koDirty=String(otherDirty);
   message.className='success';message.textContent=`Opgeslagen en herberekend: ${Number(data.scored_predictions)||0} voorspellingen met uitslag. Toernooi- en pouleklassementen zijn bijgewerkt.`;
   document.dispatchEvent(new CustomEvent('predict-results-changed'));
   ctx.onSaved?.();
  }catch(error){if(alive()){message.className='error';message.textContent='Niet opgeslagen: '+(error.message||'Verbinding mislukt. Probeer opnieuw.');}}
  finally{busy=false;setBusy(false);if(alive())controls.forEach((x,i)=>{if(x.isConnected)x.disabled=states[i];});}
 };
}
