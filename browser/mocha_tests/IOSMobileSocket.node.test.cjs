const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, '../js/global.js'), 'utf8');
const transport = source.slice(
	source.indexOf('global.proxySocketCounter = 0;'),
	source.indexOf('global.iterateCSSImages'),
);

function openSocket() {
	let now = 0;
	const requests = [];
	class Request {
		constructor() {
			this.listeners = {};
			requests.push(this);
		}
		open() {}
		send() {}
		addEventListener(event, listener) {
			this.listeners[event] = listener;
		}
		finish(status, responseText = '') {
			this.status = status;
			this.responseText = responseText;
			this.response = Uint8Array.of(0).buffer;
			this.listeners.load.call(this);
			this.listeners.loadend.call(this);
		}
	}
	const global = { app: { console: { debug() {} } } };
	const context = {
		global, window: { ThisIsTheiOSApp: true, ThisIsAMobileApp: true },
		performance: { now: () => now },
		XMLHttpRequest: Request, TextDecoder, clearInterval() {}, clearTimeout() {},
	};
	const socket = vm.runInNewContext(transport + '\nnew MobileSocket("/document")', context);
	socket.onopen = () => {};
	requests[0].finish(200, 'mobile');
	return { socket, requests, advanceTo: (time) => { now = time; } };
}

test('iOS reads after prolonged idle and drains notifications received during the request', () => {
	const { socket, requests, advanceTo } = openSocket();
	let delivered = 0;
	socket.parseIncomingArray = () => delivered++;
	advanceTo(31000);
	socket.doSend();
	advanceTo(31010);
	socket.doSend();
	assert.equal(socket.readyState, 1);
	assert.equal(requests.length, 2);
	requests[1].finish(200);
	assert.equal(requests.length, 3);
	requests[2].finish(200);
	assert.equal(delivered, 2);
	assert.equal(socket.msgInflight, 0);
});

test('iOS keeps a slow in-flight poll open instead of forcing a reconnect', () => {
	// A cold LO core can take much longer than 20s to answer; the old code
	// treated that as a dead socket and the user saw 正在重新连接 mid-edit.
	const { socket, requests, advanceTo } = openSocket();
	let closes = 0;
	socket.onclose = () => closes++;
	socket.parseIncomingArray = () => {};
	advanceTo(31000);
	socket.doSend();
	advanceTo(51000);
	socket.doSend();
	assert.equal(socket.readyState, 1);
	assert.equal(closes, 0);
	requests[1].finish(200);
	assert.equal(socket.readyState, 1);
	assert.equal(closes, 0);
});

test('iOS closes a read stalled for a full minute without new data', () => {
	const { socket, requests, advanceTo } = openSocket();
	let closes = 0;
	socket.onclose = () => closes++;
	socket.parseIncomingArray = () => assert.fail('a stale response must not reach the editor');
	advanceTo(31000);
	socket.doSend();
	advanceTo(91001);
	socket.doSend();
	assert.equal(socket.readyState, 3);
	assert.equal(closes, 1);
	requests[1].finish(200);
	assert.equal(socket.msgInflight, 0);
	assert.equal(requests.length, 2);
});

test('iOS data arriving inside the window keeps the session alive', () => {
	const { socket, requests, advanceTo } = openSocket();
	let delivered = 0;
	socket.parseIncomingArray = () => delivered++;
	advanceTo(31000);
	socket.doSend();
	advanceTo(50000);
	requests[1].finish(200); // a real payload refreshes the data timestamp
	assert.equal(delivered, 1);
	// 15s later the session is 65s old but data arrived 15s ago: still alive.
	advanceTo(65000);
	socket.doSend();
	assert.equal(socket.readyState, 1);
	assert.equal(socket.msgInflight, 1);
});

for (const idleMs of [60000, 300000, 900000]) test('iOS fresh read after '+idleMs+'ms idle keeps its healthy session',()=>{
 const {socket,requests,advanceTo}=openSocket();let closes=0,delivered=0;
 socket.onclose=()=>closes++;socket.parseIncomingArray=()=>delivered++;
 advanceTo(idleMs);socket.doSend();advanceTo(idleMs+10);socket.doSend();
 assert.equal(socket.readyState,1);assert.equal(closes,0);assert.equal(requests.length,2);
 requests[1].finish(200);requests[2].finish(200);
 assert.equal(delivered,2);assert.equal(socket.msgInflight,0);assert.equal(socket.readyState,1);
});
