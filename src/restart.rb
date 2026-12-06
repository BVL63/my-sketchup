# encoding: UTF-8
require 'base64'
module BVLKonstruktor
  def self.restart_sketchup
    return unless UI.messagebox('Перезапустить SketchUp сейчас? Модель должна быть сохранена.', MB_YESNO) == IDYES
    raise 'Перезапуск доступен только в Windows' unless Sketchup.platform == :platform_win
    model = Sketchup.active_model
    raise 'Выйдите из режима редактирования группы и повторите команду.' if model.active_path
    path = utf8_path(model.path)
    if model.modified?
      if path.empty?
        UI.messagebox('Сначала сохраните модель через Файл → Сохранить как, затем повторите перезапуск.')
        return
      end
      return unless UI.messagebox('Сохранить изменения текущей модели перед перезапуском?', MB_YESNO) == IDYES
      raise 'Не удалось сохранить модель. Перезапуск отменён.' unless model.save(path)
    end
    raise 'Модель не сохранена. Перезапуск отменён.' if model.modified?
    raise 'Файл модели не найден. Перезапуск отменён.' unless path.empty? || File.file?(path)
    require 'fiddle'
    kernel = Fiddle.dlopen('kernel32.dll')
    get_module = Fiddle::Function.new(kernel['GetModuleFileNameW'], [Fiddle::TYPE_VOIDP,Fiddle::TYPE_VOIDP,Fiddle::TYPE_LONG], Fiddle::TYPE_LONG)
    buf = "\0" * 65536
    n = get_module.call(0,Fiddle::Pointer[buf],32768)
    raise 'Не удалось определить путь к SketchUp' unless n > 0 && n < 32768
    exe = buf[0,n*2].force_encoding('UTF-16LE').encode('UTF-8')
    raise 'Не найден исполняемый файл SketchUp' unless File.file?(exe) && File.basename(exe).downcase == 'sketchup.exe'
    system_root = utf8_path(ENV['SystemRoot'] || 'C:/Windows')
    ps = File.join(system_root,'System32','WindowsPowerShell','v1.0','powershell.exe')
    raise 'Windows PowerShell не найден. Перезапустите SketchUp вручную.' unless File.file?(ps)
    # Encode all path strings as data, never interpolate them as shell syntax.
    exe64 = Base64.strict_encode64(exe.encode('UTF-8'))
    path64 = Base64.strict_encode64(path.encode('UTF-8'))
    script = "$ErrorActionPreference='Stop'; " +
      "$exe=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('#{exe64}')); " +
      "$file=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('#{path64}')); " +
      "$p=Get-Process -Id #{Process.pid} -ErrorAction SilentlyContinue; " +
      "if ($p -and -not $p.WaitForExit(20000)) { exit 2 }; " +
      "if ($file) { Start-Process -FilePath $exe -ArgumentList ('\"'+$file+'\"') } else { Start-Process -FilePath $exe }"
    encoded = Base64.strict_encode64(script.encode('UTF-16LE'))
    pid = Process.spawn(ps,'-NoProfile','-NonInteractive','-WindowStyle','Hidden','-EncodedCommand',encoded)
    Process.detach(pid)
    Sketchup.quit
  rescue StandardError => e
    UI.messagebox('Перезапуск не выполнен: '+e.message.to_s)
  end
end
