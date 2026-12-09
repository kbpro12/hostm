import express from 'express';
import session from 'express-session';
import bcrypt from 'bcryptjs';
import Database from 'better-sqlite3';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const app = express();
const port = Number(process.env.PORT || 3000);
const dbPath = process.env.DB_PATH || './data/hostm.sqlite';
fs.mkdirSync(path.dirname(dbPath), {recursive:true});
const db = new Database(dbPath);
db.pragma('journal_mode = WAL');
db.exec(`
CREATE TABLE IF NOT EXISTS users (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 username TEXT UNIQUE NOT NULL,
 email TEXT UNIQUE NOT NULL,
 password_hash TEXT NOT NULL,
 role TEXT NOT NULL DEFAULT 'user',
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS servers (
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 name TEXT NOT NULL,
 game TEXT NOT NULL DEFAULT 'Minecraft',
 status TEXT NOT NULL DEFAULT 'Offline',
 cpu_limit INTEGER NOT NULL DEFAULT 100,
 memory_mb INTEGER NOT NULL DEFAULT 2048,
 disk_mb INTEGER NOT NULL DEFAULT 10240,
 owner_id INTEGER,
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
);
`);
const userCount = db.prepare('SELECT COUNT(*) AS n FROM users').get().n;
if (userCount === 0 && process.env.HOSTM_BOOTSTRAP_ADMIN_USERNAME && process.env.HOSTM_BOOTSTRAP_ADMIN_EMAIL && process.env.HOSTM_BOOTSTRAP_ADMIN_PASSWORD) {
  const hash = bcrypt.hashSync(process.env.HOSTM_BOOTSTRAP_ADMIN_PASSWORD, 12);
  db.prepare('INSERT INTO users(username,email,password_hash,role) VALUES(?,?,?,?)')
    .run(process.env.HOSTM_BOOTSTRAP_ADMIN_USERNAME, process.env.HOSTM_BOOTSTRAP_ADMIN_EMAIL, hash, 'admin');
  console.log('HOSTM bootstrap admin created. Remove bootstrap credentials from .env and restart.');
}
app.use(express.json({limit:'1mb'}));
app.use(session({
 secret: process.env.SESSION_SECRET || crypto.randomBytes(32).toString('hex'),
 resave:false, saveUninitialized:false,
 cookie:{httpOnly:true,sameSite:'strict',secure:false,maxAge:8*60*60*1000}
}));
app.use(express.static('public'));
const safeUser = u => ({id:u.id,username:u.username,email:u.email,role:u.role});
function auth(req,res,next){ if(!req.session.user) return res.status(401).json({error:'Please log in'}); next(); }
function admin(req,res,next){ if(req.session.user?.role!=='admin') return res.status(403).json({error:'Admin access required'}); next(); }
app.post('/api/login',(req,res)=>{
 const {username,password}=req.body||{};
 if(typeof username!=='string'||typeof password!=='string'||username.length>100||password.length>200) return res.status(400).json({error:'Invalid login'});
 const u=db.prepare('SELECT * FROM users WHERE username=? OR email=?').get(username,username);
 if(!u||!bcrypt.compareSync(password,u.password_hash)) return res.status(401).json({error:'Invalid username or password'});
 req.session.regenerate(err=>{if(err)return res.status(500).json({error:'Session error'});req.session.user=safeUser(u);res.json({user:req.session.user});});
});
app.post('/api/logout',(req,res)=>req.session.destroy(()=>res.json({ok:true})));
app.get('/api/me',(req,res)=>res.json({user:req.session.user||null}));
app.get('/api/servers',auth,(req,res)=>res.json(db.prepare('SELECT id,name,game,status,cpu_limit,memory_mb,disk_mb FROM servers WHERE owner_id=? OR ?="admin" ORDER BY id DESC').all(req.session.user.id,req.session.user.role)));
app.get('/api/admin/summary',auth,admin,(req,res)=>res.json({
 users:db.prepare('SELECT COUNT(*) n FROM users').get().n,
 servers:db.prepare('SELECT COUNT(*) n FROM servers').get().n,
 online:db.prepare('SELECT COUNT(*) n FROM servers WHERE status="Online"').get().n
}));
app.get('/api/admin/users',auth,admin,(req,res)=>res.json(db.prepare('SELECT id,username,email,role,created_at FROM users ORDER BY id DESC').all()));
app.post('/api/admin/users',auth,admin,(req,res)=>{
 const {username,email,password,role='user'}=req.body||{};
 if(!username||!email||typeof password!=='string'||password.length<12||!['user','admin'].includes(role)) return res.status(400).json({error:'Provide username, email, 12+ character password, and valid role'});
 try{const hash=bcrypt.hashSync(password,12);const info=db.prepare('INSERT INTO users(username,email,password_hash,role) VALUES(?,?,?,?)').run(username,email,hash,role);res.json({id:info.lastInsertRowid});}
 catch{res.status(409).json({error:'Username or email already exists'});}
});
app.post('/api/admin/servers',auth,admin,(req,res)=>{
 const {name,game='Minecraft',owner_id=null,memory_mb=2048,disk_mb=10240,cpu_limit=100}=req.body||{};
 if(!name||name.length>100||!Number.isInteger(memory_mb)||memory_mb<256||memory_mb>1048576) return res.status(400).json({error:'Invalid server settings'});
 const info=db.prepare('INSERT INTO servers(name,game,owner_id,memory_mb,disk_mb,cpu_limit) VALUES(?,?,?,?,?,?)').run(name,game,owner_id,memory_mb,disk_mb,cpu_limit);
 res.json({id:info.lastInsertRowid});
});
app.post('/api/servers/:id/action',auth,(req,res)=>{
 const {action}=req.body||{};
 if(!['start','stop','restart'].includes(action)) return res.status(400).json({error:'Unsupported action'});
 // Starter UI only. Real agent/container action intentionally not connected.
 res.status(501).json({error:'Server lifecycle is not wired to a node agent yet.'});
});
app.get('/api/health',(req,res)=>res.json({name:'HOSTM',status:'ok'}));
app.listen(port,'0.0.0.0',()=>console.log(`HOSTM listening on ${port}`));
