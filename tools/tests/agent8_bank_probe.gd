extends SceneTree
## Agent 8 tool: synthesises the whole sound bank synchronously, prints per-sound timings/sizes
## and (optionally) writes WAV files for offline inspection.
##   godot --headless --path . --script res://tools/tests/agent8_bank_probe.gd -- [--wav-dir=/abs/dir]


func _initialize() -> void:
	var wav_dir := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--wav-dir="):
			wav_dir = a.substr(10)
	var total := 0.0
	var bytes := 0
	for id in SoundBank.all_ids():
		var t := Time.get_ticks_usec()
		var s := SoundBank.build(id)
		var ms := (Time.get_ticks_usec() - t) / 1000.0
		total += ms
		bytes += s.data.size()
		print("RUN_LOG bank %-22s %7.1f ms  %6.2f s  %4d kB  %d Hz  loop=%s" % [id, ms, s.get_length(), s.data.size() / 1024, s.mix_rate, s.loop_mode != AudioStreamWAV.LOOP_DISABLED])
		if wav_dir != "":
			s.save_to_wav("%s/%s.wav" % [wav_dir, id])
	print("RUN_LOG bank total %.0f ms single-threaded, %d sounds, %.2f MB" % [total, SoundBank.all_ids().size(), bytes / 1048576.0])
	quit()
