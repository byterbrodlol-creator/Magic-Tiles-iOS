import test from "node:test";
import assert from "node:assert/strict";
import {DatabaseSync} from "node:sqlite";
import {readFileSync} from "node:fs";

test("notification budget is rolling, shared by notification types and survives deletion",()=>{
    const db=new DatabaseSync(":memory:");
    try{
        db.exec("PRAGMA foreign_keys=ON; CREATE TABLE accounts(id TEXT PRIMARY KEY); INSERT INTO accounts VALUES ('a'),('b'),('c');");
        for(const name of ["0004_social.sql","0005_social_notice_budget.sql"]){
            db.exec(readFileSync(new URL("../migrations/"+name,import.meta.url),"utf8"));
        }
        const start=Date.now();
        const insert=db.prepare("INSERT INTO social_notices(id,recipient,actor,kind,state,created_ms) VALUES(?,?,?,?,'pending',?)");
        db.prepare("INSERT INTO social_links VALUES('a','b','a','pending',?)").run(start);
        insert.run("two","c","a","invite",start+1);
        insert.run("three","b","a","accepted",start+2);
        insert.run("four","b","a","invite",start+3);
        insert.run("five","c","a","invite",start+4);
        db.exec("DELETE FROM social_notices WHERE actor='a'; DELETE FROM social_links WHERE a='a' AND b='b';");
        assert.throws(()=>db.prepare("INSERT INTO social_links VALUES('a','b','a','pending',?)").run(start+59999),/SOCIAL_NOTICE_LIMIT/);
        assert.equal(db.prepare("SELECT COUNT(*) AS n FROM social_links").get().n,0);
        assert.throws(()=>insert.run("six","c","a","invite",start+59999),/SOCIAL_NOTICE_LIMIT/);
        insert.run("independent","a","b","invite",start+59999);
        insert.run("six","c","a","invite",start+60000);
        assert.throws(()=>insert.run("seven","b","a","invite",start+60000),/SOCIAL_NOTICE_LIMIT/);
        insert.run("seven","b","a","invite",start+60001);
        assert.equal(db.prepare("SELECT COUNT(*) AS n FROM social_notice_budget WHERE actor='a'").get().n,5);
    }finally{db.close();}
});
