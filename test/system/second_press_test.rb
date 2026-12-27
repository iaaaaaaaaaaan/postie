require "application_system_test_case"

# A second press at the same place must not press a button that came there by itself, and a press that a person means must
# not be silent. The rows of the wire and the lines of the change log use it, see steady_controller.js.
class SecondPressTest < ApplicationSystemTestCase
  test "after a press in a row, only what came to its place by itself is safe from a press" do
    visit new_session_path
    page.execute_script <<~JS
      import("second_press").then(({ swallowPressesHere }) => {
        const button = (path) => {
          const form = Object.assign(document.createElement("form"), { method: "post", action: path })
          form.append(document.createElement("button"))
          return document.body.appendChild(form).firstChild
        }
        const [ send, resume ] = [ button("/send"), button("/resume") ]
        const dialog = document.body.appendChild(document.createElement("dialog"))
        dialog.append(button("/confirm").form)

        let x = 0
        const press = (target, { away = 0 } = {}) => {
          let came = false
          target.addEventListener("click", (event) => { came = true; event.preventDefault() }, { once: true })
          target.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1, clientX: x + away, clientY: 9 }))
          return came
        }
        const point = (name, away) => dispatchEvent(new PointerEvent(name, { clientX: x + away, clientY: 9 }))
        const then = (act) => {
          x += 200
          press(send)
          swallowPressesHere()
          return act()
        }

        window.came = {
          "another button": then(() => press(resume)),
          "the same button at once": then(() => press(send)),
          "after a small move": then(() => { point("pointermove", 10); return press(resume) }),
          "beside it": then(() => press(resume, { away: 40 })),
          "after pointing elsewhere": then(() => { point("pointermove", 40); return press(resume) }),
          "after a tap elsewhere": then(() => { point("pointerdown", 40); return press(resume) }),
          "after the wheel": then(() => { dispatchEvent(new WheelEvent("wheel")); return press(resume) }),
          "after a finger that scrolls": then(() => { point("pointercancel", 0); return press(resume) }),
          "after typing": then(() => { dispatchEvent(new InputEvent("input")); return press(resume) }),
          "in a dialog": then(() => press(dialog.querySelector("button")))
        }
        then(() => setTimeout(() => {
          came["the same button after a while"] = press(send)
          document.title = "Over"
        }, 600))
      })
    JS
    assert_title "Over"

    assert_equal [ "after a small move", "another button", "the same button at once" ], page.evaluate_script("came").reject { |_, came| came }.keys.sort
    assert_equal 11, page.evaluate_script("Object.keys(came).length")
  end
end
