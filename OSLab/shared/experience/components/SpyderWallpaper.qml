import QtQuick
Item {
    id:root
    required property QtObject tokens
    property int style:0
    Rectangle { anchors.fill:parent; gradient:Gradient { GradientStop { position:0; color:root.tokens.background } GradientStop { position:1; color:root.tokens.dark?"#292930":"#E0E0E8" } } }
    Item { anchors.fill:parent; clip:true
        Repeater { model:5; delegate:Rectangle { required property int index; width:root.width*(0.65+index*.19); height:width; radius:width/2; x:root.width*(root.style===0?.54:.1)-width/2; y:root.height*(root.style===0?.60:.36)-height/2; color:"transparent"; border.width:1; border.color:root.tokens.outline; opacity:.42 } }
    }
}
