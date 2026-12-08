extends PanelContainer
## Shows the portion of the local player's totals earned by kicking other players' bombs.

@onready var _kills: Label = %Kills
@onready var _damage: Label = %Damage


func set_totals(stats: Dictionary) -> void:
	var damage := int(stats.get("damage", 0))
	visible = damage > 0
	if visible:
		_kills.text = "Kills %d" % int(stats.kills)
		_damage.text = "Damage %d" % damage
