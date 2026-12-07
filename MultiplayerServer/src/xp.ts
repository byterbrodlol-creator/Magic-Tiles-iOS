// Server-owned conversion: solo 10 XP/min, multiplayer 12 XP/min.
export const xpDay=(ms:number)=>Math.floor(ms/86_400_000);
const dayCap=36_000; // 600 XP in 1/60 XP units
export function xpActivity(db:D1Database,account:string,source:"solo"|"match",attempt:string,seconds:number,day:number){
    const units=Math.min(dayCap,Math.max(0,Math.floor(seconds))*(source==="match"?12:10));
    // Attempt identity and first credited day never change on retries.
    return db.prepare(`INSERT INTO account_xp_activity(account_id,source,attempt_id,day,units)
        SELECT id,?,?,?,? FROM accounts WHERE id=?
        ON CONFLICT(account_id,source,attempt_id) DO UPDATE SET units=MAX(units,excluded.units)`)
        .bind(source,attempt,day,units,account);
}
export function xpTotals(db:D1Database,account:string,now=Date.now()){
    return db.prepare(`WITH days AS (
        SELECT day,MIN(${dayCap},SUM(units)) AS units FROM account_xp_activity WHERE account_id=? GROUP BY day
    ) SELECT CAST(COALESCE(SUM(units),0)/60 AS INTEGER) AS xp,
      CAST(COALESCE(SUM(CASE WHEN day=? THEN units ELSE 0 END),0)/60 AS INTEGER) AS xpToday FROM days`)
      .bind(account,xpDay(now));
}
