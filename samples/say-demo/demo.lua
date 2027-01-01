-- samples/say-demo/demo.lua
-- Example script using intent only: zero coordinates, zero colors, zero box drawing code.
-- Presentation is declared once in scene setup; ADM handles layout, wrapping, timing,
-- speaker colors, talk animations, and choice positioning.

return {
  scene = {
    style = "modern",
    speech = "box_overhead",
    choices = "near_speakers",
    actors = {
      speaker_a = { name = "Guide", color = "#FFD166", voice_anims = "talk_*" },
      speaker_b = { name = "Visitor", color = "#9AD1FF", voice_anims = "talk_*" },
    },
  },
  run = function(adm)
    adm:say("speaker_a", "안녕하세요! 여기선 대사의 의도만 전달합니다.")
    return adm:ask({
      { id = "where", text = "여기는 어디예요?" },
      { id = "style", text = "연출 방식은 누가 정해요?" },
    }, function(idx, chosen)
      adm.flags.last_choice = chosen and chosen.id or idx
      if chosen and chosen.id == "where" then
        adm:say("speaker_a", "좌표와 상자 코드가 없는 각본 데모입니다.")
      else
        adm:say("speaker_a", "장면 선언을 보고 ADM 이 모두 그립니다.")
      end
    end, { speaker = "speaker_a" })
  end,
}
