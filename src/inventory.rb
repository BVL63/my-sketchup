# encoding: UTF-8
require 'cgi'
module BVLKonstruktor
  def self.inventory_escape(s)
    CGI.escapeHTML(s.to_s)
  end
  def self.inventory_walk(es, transform, path, records, lines, depth=0)
    raise 'Предел вложенности: 64' if depth > 64
    rows=[]
    all=es.to_a
    containers=all.select { |e| group_like?(e) }
    raw=all.reject { |e| group_like?(e) }
    unless raw.empty?
      summary=raw.group_by { |e| e.typename }.map { |k,v| "#{k}: #{v.length}" }.join('; ')
      lines << ('  '*depth + summary)
      rows << '<div class="raw">'+inventory_escape(summary)+'</div>'
    end
    containers.each do |e|
      raise 'Предел проверки: 5000 экземпляров' if records.length >= 5000
      tr=transform*e.transformation
      name=e.name.to_s
      name=e.definition.name.to_s if name.empty? && e.is_a?(Sketchup::ComponentInstance)
      name='(без имени)' if name.empty?
      type=e.is_a?(Sketchup::Group) ? 'Группа' : 'Компонент'
      name=type+' '+name+' [ID '+e.entityID.to_s+']'
      flags=[]
      flags << 'скрыт' if e.hidden?
      flags << 'слой выключен' if e.layer && !e.layer.visible?
      flags << 'заблокирован' if e.locked?
      flags << 'размеры' if dimension_group?(e)
      full=path+[e]
      index=records.length
      records << [full,tr]
      bb=e.definition.bounds
      pts=(0..7).map { |i| bb.corner(i).transform(tr) }
      bounds=Geom::BoundingBox.new
      pts.each { |pt| bounds.add(pt) }
      dims=[bounds.width,bounds.height,bounds.depth].map { |v| (v.to_f*25.4).round(2) }
      label=name+' — '+dims.join(' × ')+' мм'
      label+=' ('+flags.join(', ')+')' unless flags.empty?
      lines << ('  '*depth+label)
      children=inventory_walk(contents(e),tr,full,records,lines,depth+1)
      rows << '<details open><summary><button class="node" data-i="'+index.to_s+'">'+inventory_escape(label)+'</button></summary>'+children+'</details>'
    end
    rows.join
  end
  class InventoryHighlight
    attr_accessor :record
    attr_reader :active
    def initialize
      @active=false
    end
    def activate
      @active=true
    end
    def deactivate(view)
      @active=false
      view.invalidate
    end
    def suspend(view)
      @active=false
    end
    def resume(view)
      @active=true
      view.invalidate
    end
    def draw(view)
      return unless @record
      path,tr=@record
      return unless path.all? { |e| e.valid? }
      bb=path.last.definition.bounds
      pts=(0..7).map { |i| bb.corner(i).transform(tr) }
      view.drawing_color=Sketchup::Color.new(0,125,230)
      view.line_width=3
      view.draw(GL_LINES,[0,1,1,3,3,2,2,0,4,5,5,7,7,6,6,4,0,4,1,5,2,6,3,7].map { |i| pts[i] })
    end
  end
  def self.inventory
    model=Sketchup.active_model
    raise 'Выйдите из режима редактирования группы' if model.active_path
    @inventory_dialog.close if @inventory_dialog && @inventory_dialog.visible?
    records=[]
    lines=['MySketchUp 0.5.7 — Состав всей модели','Габариты: по глобальным осям, мм.']
    tree=inventory_walk(model.entities,Geom::Transformation.new,[],records,lines)
    lines.insert(2,'Групп и экземпляров компонентов: '+records.length.to_s)
    dialog=UI::HtmlDialog.new(:dialog_title=>'MySketchUp — Состав модели',:preferences_key=>'BVL.MySketchUp.Inventory',:scrollable=>true,:resizable=>true,:width=>650,:height=>550,:style=>UI::HtmlDialog::STYLE_DIALOG)
    @inventory_dialog=dialog
    tool=InventoryHighlight.new
    html=<<-HTML
<!doctype html><html><head><meta charset="utf-8"><style>
body{font:13px Segoe UI,Arial;margin:12px;color:#222}header{position:sticky;top:0;background:white;padding:5px 0 10px;z-index:1}details{margin-left:16px}summary{white-space:normal;cursor:pointer;padding:2px 0}button{font:inherit;cursor:pointer}.node{background:none;border:0;text-align:left;padding:3px;color:inherit}.node.sel{background:#dbeafe;border-radius:3px}.raw{margin:3px 0 3px 32px;color:#777;font-size:12px}header button{margin-right:5px}
</style></head><body><header><b>Вся модель — #{records.length} групп и экземпляров</b><p><button onclick="fold(true)">Развернуть</button><button onclick="fold(false)">Свернуть</button><button onclick="sketchup.save_inventory()">Сохранить отчёт</button></p></header>#{tree}<script>
function fold(open){Array.prototype.forEach.call(document.querySelectorAll('details'),function(d){d.open=open;});}
Array.prototype.forEach.call(document.querySelectorAll('.node'),function(b){b.onclick=function(e){e.preventDefault();e.stopPropagation();Array.prototype.forEach.call(document.querySelectorAll('.sel'),function(x){x.classList.remove('sel');});b.classList.add('sel');sketchup.highlight_inventory(Number(b.getAttribute('data-i')));};});
</script></body></html>
    HTML
    dialog.set_html(html)
    dialog.add_action_callback('highlight_inventory') do |ctx,index|
      if Sketchup.active_model==model && index.is_a?(Numeric) && index.to_i.between?(0,records.length-1)
        tool.record=records[index.to_i]
        model.tools.push_tool(tool) unless tool.active
        model.active_view.invalidate
      end
    end
    dialog.add_action_callback('save_inventory') do |ctx|
      file=UI.savepanel('Сохранить состав модели','','MySketchUp_inventory.txt')
      if file
        file+='.txt' unless file.downcase.end_with?('.txt')
        if !File.exist?(file) || UI.messagebox('Заменить файл?',MB_YESNO)==IDYES
          File.open(file,'wb') { |io| io.write("\uFEFF"+lines.join("\n")) }
        end
      end
    end
    dialog.set_on_closed do
      tool.record=nil
      model.tools.pop_tool if tool.active
      model.active_view.invalidate
    end
    dialog.show
  rescue StandardError=>e
    UI.messagebox('Состав модели: '+e.message.to_s)
  end
end
