# Style

We write code for the next person who reads it. The code itself shows what it is for, so most files need no comment. When a method is hard to follow, we make it simpler instead of explaining it.

## One thought on a line

A line has up to 120 characters, and most have far fewer. A line that needs more does more than one thing: give the middle result a name, or move a part into a method. A call or a list that is still too long has each of its elements on a line of its own.

```ruby
# Bad
[ subject || alarm, reason || GENERIC.tells(inner)[:what] ].filter_map { first_line(it) }.join(": ")

# Good
def sentence
  [ headline, reason ].compact.join(": ")
end
```

## Say it in code

A name says what a thing is for: a class, a method, a constant, a variable in the middle of a method. When we feel the need for a comment, we look for the name first.

A comment is the exception. It says what no name can: a rule of another system, with a link to it, or a danger that nobody sees, such as the order of two locks. It takes a sentence. It never says what the next line does, how the code came to be, or what somebody measured. What Rails writes into a file of its own, such as those in `config/`, stays. An example is fine where a pattern is hard to read, or a text is put together: `# As in "#418: Charge each invoice once"`.

```ruby
# Bad
# How many due deliveries the destination gets before this one, in its line.
def ahead

# Good
def deliveries_before_this_one
```

## A class for each kind

What differs from one kind to another is a method that each kind has, in a class of its own. It is not a table of lambdas, and not a `case` in every place that asks. The class that they share lists them, and does what is the same for all. What only some of them need is an empty method there.

```ruby
# Bad
new(key: "github", sends: ->(webhook) { webhook.headers.key?("x-github-event") }, …)

# Good
class Source::Kind::Github < Source::Kind
  def sends?(webhook)
    webhook.headers.key?("x-github-event")
  end
end
```

A lambda is fine where Rails asks for one: a scope, a condition of a callback, a default.

## Ask the object

We use `if` and `case … when`, and questions that an object answers. We do not use pattern matching (`case … in`, `=>`) to take an object apart. `case … in` raises for a value that it does not know, and `case … when` goes on without a word. So a `case … when` that has to know every value ends in an `else` that raises.

```ruby
# Bad
case outcome
in Destination::Delivered then update!(status: :delivered)
in Destination::Rejected(exchange:) then fail_for target.fault_in(exchange)
end

# Good
if outcome.delivered?
  delivered!
else
  fail_for target.fault_in(outcome.exchange)
end
```

## Conditionals

We write out both branches, and the answer to a `when` has a line of its own. Where there is nothing to say otherwise, `value if condition` is enough. A guard clause stands on the first line of a method that goes on for a while, and nowhere else. A ternary chooses between two short values, never inside another one and never inside a string that a person reads.

## Methods

- `def … end`, also for one line. No `def name = value`.
- Public methods first, then private ones in the order in which they are called, so the code reads from top to bottom.
- A method stays on one level: it tells the steps, or it does one of them.
- `it` stands in a block of one short call. Anywhere else the value has a name. We do not chain `then` and `tap` to save a variable.

## Sentences and HTML

A sentence that a person reads is whole in one place, in a template or in a small object for that sentence. Helpers choose between sentences. They do not glue words together. Where a part of a sentence can be missing, each part is a method with a name, and one line joins them.

## The front end

The server makes the HTML, and it holds the state. JavaScript does not build pages and does not remember what is on them.

We take the first of these that does the job:

1. HTML and CSS: a link, a form, `<details>`, `<dialog>`, `popover`, `:has()`, `overflow-anchor`.
2. Turbo Drive, and a page refresh with morphing when something changed elsewhere.
3. A Turbo Frame for a part that loads or changes on its own. A Turbo Stream when one answer changes several parts.
4. A Stimulus controller that does one small thing on any page.
5. A library that is made for the job, such as an editor for rich text.
6. Our own JavaScript, when a person would miss what none of these can do.

**A live page** reads itself again and morphs. What a person works in, such as an open form, has an `id` and is `data-turbo-permanent` for as long as they work in it, and nothing else is kept by hand. We do not patch Turbo, and we do not keep a second record of what it knows.

**What the browser does, we leave to it:** undo, copy, selection, focus, scrolling. When we find ourselves writing one of these again, we built the wrong thing.

**When a behavior takes much code, we change the behavior.** A button that says "3 new events" is better than a script that holds every line in its place while new ones come.

**A controller** has a name that says what it does and not where it stands: `filter`, `clipboard`. It keeps its state in the DOM and in its values, fits on two screens, and knows nothing of other controllers but through events and outlets.

## JavaScript

The rules for Ruby hold here too. Small functions with names, one element on a line, private methods with `#`.

## Tests

A test reads as setup, action, expectation. A value that matters stands in the test. A long literal goes on lines of its own.

## What RuboCop checks

RuboCop checks the length of a line, `def … end`, and the ternary that is inside another one or takes several lines. The person who writes and the person who reviews check the rest.

The files that do not follow these rules yet are in `.rubocop_todo.yml`. No file is added there. `bin/ci` fails while a file on that list follows the rules, so take the file off when you have cleaned it.
