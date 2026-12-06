# encoding: UTF-8
require 'json'
require 'digest/sha2'
require 'fileutils'
require 'tmpdir'
require 'securerandom'
module BVLKonstruktor
  UPDATE_VERSION = '0.6.3' unless const_defined?(:UPDATE_VERSION)
  UPDATE_BASE = 'https://raw.githubusercontent.com/BVL63/my-sketchup/main/' unless const_defined?(:UPDATE_BASE)
  def self.update_fetch(url, quiet = false, &block)
    raise 'Проверка уже выполняется' if @update_request
    @update_request = Sketchup::Http::Request.new(url)
    ok = @update_request.start do |request, response|
      @update_request = nil
      begin
        raise "HTTP #{response.status_code}" unless response.status_code == 200
        block.call(response.body)
      rescue Interrupt
        @update_busy ? finish_update('Установка отменена') : UI.messagebox('Установка отменена')
      rescue StandardError => e
        if @update_busy
          finish_update(e.message)
        else
          UI.messagebox("MySketchUp: #{e.message}") unless quiet
        end
      end
    end
    unless ok
      @update_request = nil
      raise 'Не удалось начать запрос'
    end
  end
  def self.check_update(quiet = false)
    if @update_busy || @update_request
      UI.messagebox('Обновление уже выполняется.') unless quiet
      return
    end
    update_fetch(UPDATE_BASE + 'latest.json?t=' + Time.now.to_i.to_s, quiet) do |body|
      data = JSON.parse(body.dup.force_encoding(Encoding::UTF_8))
      v = data['version'].to_s
      raise 'Некорректный номер версии' unless v =~ /\A\d+\.\d+\.\d+\z/
      if (v.split('.').map(&:to_i) <=> UPDATE_VERSION.split('.').map(&:to_i)) <= 0
        UI.messagebox("Установлена версия #{UPDATE_VERSION}. Новых версий нет.") unless quiet
      else
        sha = data['sha256'].to_s
        raise 'Некорректная контрольная сумма' unless sha =~ /\A[0-9a-f]{64}\z/
        if UI.messagebox("Доступна версия #{v}. Сохраните модель перед установкой. Установить обновление?", MB_YESNO) == IDYES
          start_install(v,sha)
        end
      end
    end
  rescue StandardError => e
    UI.messagebox("MySketchUp: #{e.message}") unless quiet
  end
  def self.update_stage(n)
    labels=['Загрузка обновления','Проверка контрольной суммы','Создание резервной копии','Установка обновления']
    @update_stage=n
    Sketchup.set_status_text('MySketchUp: '+labels[n]+'...')
    if @update_dialog && @update_dialog.visible?
      @update_dialog.execute_script("stage(#{n})")
    end
  end
  def self.finish_update(error=nil)
    dir=@update_temp
    @update_temp=nil
    @update_busy=false
    @update_request=nil
    begin
      FileUtils.remove_entry(dir) if dir && File.directory?(dir)
    rescue StandardError
      # Temporary file cleanup must not hide the installation result.
    end
    dialog=@update_dialog
    @update_dialog=nil
    dialog.close if dialog && dialog.visible?
    Sketchup.set_status_text('')
    if error
      UI.messagebox("MySketchUp: #{error}")
    else
      offer_restart
    end
  end
  def self.update_step(n,&block)
    update_stage(n)
    UI.start_timer(0.15,false) do
      begin
        block.call if @update_busy
      rescue StandardError, Interrupt => e
        finish_update(e.message)
      end
    end
  end
  def self.start_install(v,sha)
    @update_busy=true
    @update_stage=0
    begin
      dialog=UI::HtmlDialog.new(:dialog_title=>'MySketchUp — Обновление',:width=>390,:height=>245,:resizable=>false,:scrollable=>false,:style=>UI::HtmlDialog::STYLE_DIALOG)
      @update_dialog=dialog
      dialog.set_html(<<-HTML)
<!doctype html><html><head><meta charset="utf-8"><style>body{font:13px 'Segoe UI',Arial;margin:15px;color:#222}h3{margin:0 0 12px;font-size:15px}p{margin:8px 0}.mark{display:inline-block;width:22px;color:#777}.active{font-weight:bold;color:#1769aa}.done .mark{color:#27834c}small{color:#666}</style></head><body><h3>Установка версии #{v}</h3><p id="s0"><span class="mark">○</span>Загрузка обновления</p><p id="s1"><span class="mark">○</span>Проверка контрольной суммы</p><p id="s2"><span class="mark">○</span>Создание резервной копии</p><p id="s3"><span class="mark">○</span>Установка обновления</p><small>Не закрывайте SketchUp. Закрытие этого окна не отменяет установку.</small><script>function stage(n){for(var i=0;i<4;i++){var p=document.getElementById('s'+i);p.className=i<n?'done':i===n?'active':'';p.firstChild.textContent=i<n?'✓':i===n?'●':'○';}}stage(0);document.addEventListener('DOMContentLoaded',function(){sketchup.update_ready();});</script></body></html>
      HTML
      dialog.add_action_callback('update_ready') { |ctx| dialog.execute_script("stage(#{@update_stage})") if @update_busy && @update_dialog==dialog }
      dialog.set_on_closed { @update_dialog=nil if @update_dialog==dialog }
      dialog.show
    rescue StandardError
      @update_dialog=nil
    end
    update_step(0) do
      update_fetch(UPDATE_BASE+'MySketchUp_'+v+'.rbz') do |bytes|
        update_step(1) do
          raise 'Пакет поврежден' unless Digest::SHA256.hexdigest(bytes)==sha && bytes[0,2]=='PK'
          @update_temp=File.join(utf8_path(Sketchup.temp_dir),'mysketchup-'+SecureRandom.hex(12))
          Dir.mkdir(@update_temp)
          path=File.join(@update_temp,'MySketchUp_'+v+'.rbz')
          File.open(path,'wb') { |io| io.write(bytes) }
          update_step(2) do
            backup_current
            update_step(3) do
              raise 'Установка не завершена' unless Sketchup.install_from_archive(path)
              finish_update
            end
          end
        end
      end
    end
  rescue StandardError => e
    finish_update(e.message)
  end
  def self.offer_restart
    UI.messagebox('Обновление успешно установлено.')
    restart_sketchup
  end
  def self.utf8_path(value)
    value.to_s.encode(Encoding::UTF_8)
  end
  def self.backup_dir
    File.join(utf8_path(ENV['LOCALAPPDATA'] || Sketchup.temp_dir), 'MySketchUp', 'backup')
  end
  def self.backup_current
    root = File.dirname(File.dirname(utf8_path(__FILE__)))
    target = File.join(backup_dir, UPDATE_VERSION)
    FileUtils.mkdir_p(target)
    FileUtils.cp(File.join(root,'konstruktor.rb'),target)
    FileUtils.cp_r(File.join(root,'konstruktor'),target)
  end
  def self.restore_backup
    path = UI.select_directory(:title => 'Выберите папку резервной версии', :directory => backup_dir)
    return unless path
    path = utf8_path(path)
    raise 'Выберите папку резервной версии MySketchUp' unless File.file?(File.join(path,'konstruktor.rb')) && File.file?(File.join(path,'konstruktor','main.rb'))
    return unless UI.messagebox('Восстановить выбранную версию? Сохраните модель.', MB_YESNO) == IDYES
    root = File.dirname(File.dirname(utf8_path(__FILE__)))
    FileUtils.cp(File.join(path,'konstruktor.rb'), root)
    FileUtils.cp_r(File.join(path,'konstruktor'), root)
    UI.messagebox('Резервная версия восстановлена. Перезапустите SketchUp.')
  rescue StandardError => e
    UI.messagebox(e.message)
  end
end
