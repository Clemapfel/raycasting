var server = Server.default;


var asset_path = thisProcess.nowExecutingPath.dirname;
var as_buffer = Buffer.read(server, asset_path +/+ "choir_a_sharp.wav");
var ds_buffer = Buffer.read(server, asset_path +/+ "choir_d_sharp.wav");
var fs_buffer = Buffer.read(server, asset_path +/+ "choir_f_sharp.wav");

// ### MIDI ###

MIDIClient.init;
MIDIIn.connectAll;

server.waitForBoot {
var dir = thisProcess.nowExecutingPath;

	thisProcess.nowExecutingPath.dirname.postln;
};