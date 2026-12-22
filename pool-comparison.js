const esc=x=>String(x??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const score=(h,a)=>h==null||a==null?'—':esc(h)+' - '+esc(a);
const scoreTone=(m,h,a)=>h==null||a==null?'unpredicted':m.status!=='finished'||m.home_score==null||m.away_score==null?'pending':h===m.home_score&&a===m.away_score?'exact':Math.sign(h-a)===Math.sign(m.home_score-m.away_score)?'winner':'wrong';
const predictionScore=(m,h,a)=>h==null||a==null?score(h,a):'<span class="score-tone score-tone-'+scoreTone(m,h,a)+'">'+score(h,a)+'</span>';
function comparisonResult(x){
 if(x.home_score!=null && x.away_score!=null) return score(x.home_score,x.away_score);
 const {my_home:h,my_away:a,their_home:k,their_away:b}=x;
 if([h,a,k,b].some(v=>v==null)) return '—';
 const [dot,label]=h===k && a===b?['exact','Exact dezelfde voorspelling']:Math.sign(h-a)===Math.sign(k-b)?['winner','Zelfde winnaar, andere score']:['other','Andere winnaar'];
 return `<span class="comparison-dot comparison-dot-${dot}" role="img" aria-label="${label}" title="${label}"></span>`;
}
export async function loadPoolComparison(host,ctx,pool,member,name,kind='pool'){
 const target=document.createElement('section');host.replaceChildren(target);
 const active=()=>target.isConnected&&ctx.isCurrent();target.innerHTML='<h3>Voorspellingen vergelijken</h3><p role="status">Laden…</p>';target.scrollIntoView({block:'nearest'});
 try{const r=await ctx.supabase.rpc(kind==='tournament'?'get_tournament_prediction_comparison':'get_pool_prediction_comparison',{[kind==='tournament'?'p_tournament':'p_pool']:pool.id,p_member:member,p_round:null});if(!active())return;if(r.error)throw r.error;const rows=r.data||[];
 const rounds=[...new Map(rows.map(x=>[x.round_id,x.round_name])).entries()];
 target.innerHTML=`<h3>Jij en ${esc(name)}</h3><p class="hint">Alleen wedstrijden waarvoor voorspellen gesloten is.</p><label>Ronde<select data-compare-round><option value="">Alle rondes</option>${rounds.map(([id,n])=>`<option value="${esc(id)}">${esc(n)}</option>`).join('')}</select></label><div class="table-wrap" data-comparison></div>`;
 const draw=()=>{const round=target.querySelector('select').value,list=rows.filter(x=>!round||x.round_id===round);target.querySelector('[data-comparison]').innerHTML=list.length?`<table class="comparison-table"><thead><tr><th>Ronde / wedstrijd</th><th>Jouw voorspelling</th><th>${esc(name)}</th><th class="result-column">Uitslag</th><th>Jouw punten</th><th>Punten medespeler</th></tr></thead><tbody>${list.map(x=>`<tr><td><small>${esc(x.round_name)}</small><br>${esc(x.home_name)} – ${esc(x.away_name)}</td><td>${predictionScore(x,x.my_home,x.my_away)}</td><td>${predictionScore(x,x.their_home,x.their_away)}</td><td class="result-column">${comparisonResult(x)}</td><td>${x.my_points??'—'}</td><td>${x.their_points??'—'}</td></tr>`).join('')}</tbody></table>`:'<p>Er zijn nog geen voorspellingen beschikbaar om te vergelijken.</p>';};target.querySelector('select').onchange=draw;draw();
 }catch(e){if(active()){target.innerHTML='<p class="error" role="alert"></p><button class="ghost">Opnieuw proberen</button>';target.querySelector('p').textContent=e.message;target.querySelector('button').onclick=()=>loadPoolComparison(host,ctx,pool,member,name,kind);}}
}
export const loadTournamentComparison=(host,ctx,id,member,name)=>loadPoolComparison(host,ctx,{id},member,name,'tournament');

export async function showMatchPoolComparison(ctx,tournament,match,outcome=''){
 document.getElementById('match-pool-dialog')?.close();
 const dialog=document.createElement('dialog');dialog.id='match-pool-dialog';dialog.className='match-pool-dialog';dialog.setAttribute('aria-labelledby','match-pool-title');
 dialog.innerHTML=`<div class="row"><h2 id="match-pool-title">Wedstrijddetails</h2><button type="button" class="ghost mini" data-close-match aria-label="Sluiten">✕</button></div><h3>${esc(match.home_name)} – ${esc(match.away_name)}</h3><p class="match-popup-score">Uitslag: ${score(match.home_score,match.away_score)}</p>${outcome?`<p class="match-popup-outcome">${esc(outcome)}</p>`:''}<div data-popup-content role="status">Poules laden…</div>`;
 document.body.append(dialog);dialog.querySelector('[data-close-match]').onclick=()=>dialog.close();dialog.addEventListener('close',()=>dialog.remove(),{once:true});dialog.showModal();
 ctx.signal?.addEventListener('abort',()=>{dialog.close();dialog.remove();},{once:true});
 const alive=()=>dialog.isConnected&&!ctx.signal?.aborted&&ctx.isCurrent();const host=dialog.querySelector('[data-popup-content]');
 try{const all=ctx.appAdmin===true;let mine=[];if(!all){const [memberships,pools]=await Promise.all([ctx.supabase.from('pool_members').select('pool_id').eq('user_id',ctx.userId),ctx.supabase.from('pools').select('id,name,tournament_id,owner_id').eq('tournament_id',tournament)]);if(!alive())return;if(memberships.error||pools.error)throw memberships.error||pools.error;
 const ids=new Set((memberships.data||[]).map(x=>x.pool_id));mine=(pools.data||[]).filter(x=>x.tournament_id===tournament&&ids.has(x.id)).sort((a,b)=>Number(b.owner_id===ctx.userId)-Number(a.owner_id===ctx.userId)||a.name.localeCompare(b.name));
 if(!mine.length){host.textContent='Je doet voor dit spel nog niet mee aan een poule.';return;}}
 host.innerHTML=all?'<h4>Alle toernooideelnemers</h4><div data-match-members></div>':`<label>Jouw poule<select data-match-pool>${mine.map(p=>`<option value="${esc(p.id)}">${esc(p.name)}</option>`).join('')}</select></label><div data-match-members></div>`;
 const select=host.querySelector('select'),list=host.querySelector('[data-match-members]');let version=0;
 async function load(){const request=++version;list.textContent='Voorspellingen laden…';try{const r=await ctx.supabase.rpc(all?'get_match_admin_comparison':'get_match_pool_comparison',all?{p_match:match.id}:{p_match:match.id,p_pool:select.value});if(!alive()||request!==version)return;if(r.error)throw r.error;if(!r.data?.visible){list.textContent='Voorspellingen worden zichtbaar zodra voorspellen voor deze wedstrijd sluit.';return;}const rows=r.data.members||[];let page=0;const pages=Math.max(1,Math.ceil(rows.length/10));function draw(){list.innerHTML=rows.length?`<div class="table-wrap"><table><thead><tr><th>Speler</th><th>Voorspelling</th><th>Punten</th></tr></thead><tbody>${rows.slice(page*10,page*10+10).map(x=>`<tr ${x.user_id===ctx.userId?'class="my-pool-prediction"':''}><td>${esc(x.display_name)}${x.user_id===ctx.userId?' <small>(jij)</small>':''}</td><td>${predictionScore(match,x.predicted_home,x.predicted_away)}</td><td>${x.points??'—'}</td></tr>`).join('')}</tbody></table></div>${pages>1?`<div class="ranking-pagination"><button class="ghost mini" data-popup-prev ${page===0?'disabled':''}>Vorige</button><span>Pagina ${page+1} van ${pages}</span><button class="ghost mini" data-popup-next ${page===pages-1?'disabled':''}>Volgende</button></div>`:''}`:'<p>Geen deelnemers gevonden.</p>';list.querySelector('[data-popup-prev]')?.addEventListener('click',()=>{page--;draw();});list.querySelector('[data-popup-next]')?.addEventListener('click',()=>{page++;draw();});}draw();
 }catch(error){if(alive()&&request===version){list.innerHTML='<p class="error" role="alert"></p><button class="ghost mini">Opnieuw proberen</button>';list.querySelector('p').textContent=error.message;list.querySelector('button').onclick=load;}}}
 if(select)select.onchange=load;await load();
 }catch(error){if(alive())host.textContent='Vergelijken laden mislukt: '+error.message;}
}

export function renderLeaderboard(host,rows,onMember,options={}){
 let page=0;const size=10,pages=Math.max(1,Math.ceil(rows.length/size));
 function draw(){host.innerHTML=rows.length?`<div class="table-wrap"><table class="ranking-table"><thead><tr><th>#</th><th>Naam</th><th>Punten</th>${options.detailed?'<th>Winnaar</th><th>Exact</th>':''}</tr></thead><tbody>${rows.slice(page*size,(page+1)*size).map(r=>`<tr><td>${esc(r.rank_position)}</td><td><button type="button" class="name-link" data-ranking-member="${esc(r.user_id)}">${esc(r.display_name)}</button>${r.user_id===options.userId?' <small>(jij)</small>':''}</td><td>${esc(r.earned_points)}</td>${options.detailed?`<td>${esc(r.correct_winners)} <small class="winner-rate" title="Percentage juiste winnaars van je voorspellingen met een uitslag">(${Number(r.scored_predictions)>0 ? Math.round(100*Number(r.correct_winners)/Number(r.scored_predictions))+'%' : '—'})</small></td><td>${esc(r.exact_scores)}</td>`:''}</tr>`).join('')}</tbody></table></div>${pages>1?`<div class="ranking-pagination"><button class="ghost mini" data-ranking-prev ${page===0?'disabled':''}>Vorige</button><span>Pagina ${page+1} van ${pages}</span><button class="ghost mini" data-ranking-next ${page===pages-1?'disabled':''}>Volgende</button></div>`:''}<section data-ranking-comparison></section>`:'<p>Nog geen deelnemers in het klassement.</p>';
 host.querySelectorAll('[data-ranking-member]').forEach(b=>b.onclick=()=>onMember(host.querySelector('[data-ranking-comparison]'),b.dataset.rankingMember,b.textContent));
 host.querySelector('[data-ranking-prev]')?.addEventListener('click',()=>{page--;draw();});host.querySelector('[data-ranking-next]')?.addEventListener('click',()=>{page++;draw();});
 }draw();
}
