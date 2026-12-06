# encoding: UTF-8
module BVLKonstruktor
  OBJECT_CATEGORIES = {'Деталь'=>'part','Крепёж'=>'fastener','Фурнитура'=>'hardware'}.freeze
  def self.object_category(node)
    node.get_attribute('Konstruktor','category','part').to_s
  end
  def self.object_properties
    model=Sketchup.active_model
    sel=model.selection.to_a
    raise 'Выберите одну группу или экземпляр компонента.' unless sel.length==1 && group_like?(sel[0])
    node=sel[0]
    raise 'Служебные размеры не являются деталями.' if dimension_group?(node)
    category=OBJECT_CATEGORIES.key(object_category(node)) || 'Деталь'
    name=node.get_attribute('Konstruktor','object_name',node.name.to_s).to_s
    size=node.get_attribute('Konstruktor','object_size','').to_s
    code=node.get_attribute('Konstruktor','object_code','').to_s
    values=UI.inputbox(['Категория','Наименование','Типоразмер','Артикул'],[category,name,size,code],[OBJECT_CATEGORIES.keys.join('|'),'','',''],'Свойства объекта')
    return unless values
    key=OBJECT_CATEGORIES[values[0]]
    raise 'Неизвестная категория' unless key
    raise 'Укажите наименование крепежа или фурнитуры' if key!='part' && values[1].to_s.strip.empty?
    started=false
    model.start_operation('MySketchUp: свойства объекта',true)
    started=true
    node.set_attribute('Konstruktor','category',key)
    node.set_attribute('Konstruktor','object_name',values[1].to_s.strip[0,120])
    node.set_attribute('Konstruktor','object_size',values[2].to_s.strip[0,120])
    node.set_attribute('Konstruktor','object_code',values[3].to_s.strip[0,120])
    model.commit_operation
    started=false
    if key!='part'
      UI.messagebox('Свойства сохранены. Экспорт крепежа и фурнитуры пока не реализован; экспорт такой модели будет остановлен, чтобы не потерять данные.')
    else
      UI.messagebox('Свойства сохранены.')
    end
  rescue StandardError=>e
    model.abort_operation if started
    UI.messagebox(e.message)
  end
end
